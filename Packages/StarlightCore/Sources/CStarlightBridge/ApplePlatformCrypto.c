#define __STDC_WANT_LIB_EXT1__ 1

#include "Limelight.h"
#include "PlatformCrypto.h"

#include <CommonCrypto/CommonCryptor.h>
#include <Security/SecRandom.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern bool starlight_aes_gcm_encrypt(const unsigned char* key, int keyLength,
                                      const unsigned char* iv, int ivLength,
                                      const unsigned char* inputData, int inputDataLength,
                                      unsigned char* outputData,
                                      unsigned char* tag, int tagLength);

extern bool starlight_aes_gcm_decrypt(const unsigned char* key, int keyLength,
                                      const unsigned char* iv, int ivLength,
                                      const unsigned char* tag, int tagLength,
                                      const unsigned char* inputData, int inputDataLength,
                                      unsigned char* outputData);

struct evp_cipher_ctx_st {
    CCCryptorRef cryptor;
    bool isEncrypt;
    bool usePadding;
};

static int addPkcs7PaddingInPlace(unsigned char* plaintext, int plaintextLen) {
    int paddedLength = ROUND_TO_PKCS7_PADDED_LEN(plaintextLen);
    unsigned char paddingByte = (unsigned char)(16 - (plaintextLen % 16));
    memset(&plaintext[plaintextLen], paddingByte, (size_t)(paddedLength - plaintextLen));
    return paddedLength;
}

static bool isReplayedMessage(PPLT_CRYPTO_CONTEXT ctx, int algorithm, int flags,
                              unsigned char replayWindowIndex, unsigned int sequenceNumber) {
    if (algorithm == ALGORITHM_AES_CBC || (flags & CIPHER_FLAG_NO_REPLAY_CHECK)) {
        return false;
    }

    if (replayWindowIndex >= ctx->replayWindowCount) {
        return true;
    }

    PREPLAY_WINDOW window = &ctx->replayWindows[replayWindowIndex];
    if (!window->decryptedAuthedMessage) {
        return false;
    }

    uint32_t diff = sequenceNumber - window->lastDecryptedAuthedSeqNum;
    if (diff > 0 && diff < 0x80000000U) {
        return false;
    }

    if (diff == 0) {
        return true;
    }

    uint32_t offset = window->lastDecryptedAuthedSeqNum - sequenceNumber;
    if (offset >= REPLAY_WINDOW_SIZE) {
        return true;
    }

    int wordIndex = (int)(offset / 64);
    int bitIndex = (int)(offset % 64);
    return (window->replayWindow[wordIndex] & ((uint64_t)1 << bitIndex)) != 0;
}

static void shiftReplayWindow(PREPLAY_WINDOW window, uint32_t shift) {
    if (shift >= REPLAY_WINDOW_SIZE) {
        memset(window->replayWindow, 0, sizeof(window->replayWindow));
        window->replayWindow[0] = 1;
        return;
    }

    int wordShift = (int)(shift / 64);
    int bitShift = (int)(shift % 64);

    for (int i = REPLAY_WINDOW_WORDS - 1; i >= 0; i--) {
        uint64_t val = 0;
        if (i >= wordShift) {
            val = window->replayWindow[i - wordShift] << bitShift;
            if (bitShift > 0 && i > wordShift) {
                val |= window->replayWindow[i - wordShift - 1] >> (64 - bitShift);
            }
        }
        window->replayWindow[i] = val;
    }

    window->replayWindow[0] |= 1;
}

static void recordSuccessfulAuthenticatedDecryption(PPLT_CRYPTO_CONTEXT ctx, int flags,
                                                    unsigned char replayWindowIndex,
                                                    unsigned int sequenceNumber) {
    if (flags & CIPHER_FLAG_NO_REPLAY_CHECK) {
        return;
    }

    if (replayWindowIndex >= ctx->replayWindowCount) {
        return;
    }

    PREPLAY_WINDOW window = &ctx->replayWindows[replayWindowIndex];
    if (!window->decryptedAuthedMessage) {
        window->decryptedAuthedMessage = true;
        window->lastDecryptedAuthedSeqNum = sequenceNumber;
        memset(window->replayWindow, 0, sizeof(window->replayWindow));
        window->replayWindow[0] = 1;
        return;
    }

    uint32_t diff = sequenceNumber - window->lastDecryptedAuthedSeqNum;
    if (diff > 0 && diff < 0x80000000U) {
        shiftReplayWindow(window, diff);
        window->lastDecryptedAuthedSeqNum = sequenceNumber;
    }
    else if (diff >= 0x80000000U) {
        uint32_t offset = window->lastDecryptedAuthedSeqNum - sequenceNumber;
        if (offset < REPLAY_WINDOW_SIZE) {
            int wordIndex = (int)(offset / 64);
            int bitIndex = (int)(offset % 64);
            window->replayWindow[wordIndex] |= ((uint64_t)1 << bitIndex);
        }
    }
}

PPLT_CRYPTO_CONTEXT PltCreateCryptoContext(unsigned char replayWindowCount) {
    size_t size = sizeof(PLT_CRYPTO_CONTEXT) + ((size_t)replayWindowCount * sizeof(REPLAY_WINDOW));
    PPLT_CRYPTO_CONTEXT ctx = (PPLT_CRYPTO_CONTEXT)calloc(1, size);
    if (ctx == NULL) {
        return NULL;
    }

    ctx->ctx = (EVP_CIPHER_CTX*)calloc(1, sizeof(struct evp_cipher_ctx_st));
    if (ctx->ctx == NULL) {
        free(ctx);
        return NULL;
    }

    ctx->replayWindowCount = replayWindowCount;
    return ctx;
}

void PltDestroyCryptoContext(PPLT_CRYPTO_CONTEXT ctx) {
    if (ctx == NULL) {
        return;
    }

    if (ctx->ctx != NULL) {
        if (ctx->ctx->cryptor != NULL) {
            CCCryptorRelease(ctx->ctx->cryptor);
            ctx->ctx->cryptor = NULL;
        }
        free(ctx->ctx);
        ctx->ctx = NULL;
    }

    free(ctx);
}

bool PltEncryptMessage(PPLT_CRYPTO_CONTEXT ctx, int algorithm, int flags,
                       unsigned char* key, int keyLength,
                       unsigned char* iv, int ivLength,
                       unsigned char* tag, int tagLength,
                       unsigned char* inputData, int inputDataLength,
                       unsigned char* outputData, int* outputDataLength) {
    if (ctx == NULL || key == NULL || iv == NULL || outputDataLength == NULL) {
        return false;
    }

    if (algorithm == ALGORITHM_AES_GCM) {
        if (tag == NULL || tagLength <= 0 || inputDataLength < 0) {
            return false;
        }
        if (!starlight_aes_gcm_encrypt(key, keyLength, iv, ivLength,
                                       inputData, inputDataLength,
                                       outputData, tag, tagLength)) {
            return false;
        }
        *outputDataLength = inputDataLength;
        ctx->initialized = true;
        return true;
    }

    if (algorithm == ALGORITHM_AES_CBC) {
        if (inputData == NULL || outputData == NULL || inputDataLength < 0) {
            return false;
        }

        if (flags & CIPHER_FLAG_FINISH) {
            size_t outCapacity = (size_t)ROUND_TO_PKCS7_PADDED_LEN(inputDataLength);
            size_t outMoved = 0;
            CCCryptorStatus status = CCCrypt(
                kCCEncrypt,
                kCCAlgorithmAES,
                kCCOptionPKCS7Padding,
                key, (size_t)keyLength,
                iv,
                inputData, (size_t)inputDataLength,
                outputData, outCapacity,
                &outMoved
            );
            if (status != kCCSuccess) {
                return false;
            }
            *outputDataLength = (int)outMoved;
            ctx->initialized = true;
            return true;
        }

        int effectiveInputLen = inputDataLength;
        if (flags & CIPHER_FLAG_PAD_TO_BLOCK_SIZE) {
            effectiveInputLen = addPkcs7PaddingInPlace(inputData, inputDataLength);
        }

        if (!ctx->initialized || ctx->ctx->cryptor == NULL) {
            CCCryptorStatus status = CCCryptorCreate(
                kCCEncrypt,
                kCCAlgorithmAES,
                0,
                key, (size_t)keyLength,
                iv,
                &ctx->ctx->cryptor
            );
            if (status != kCCSuccess) {
                return false;
            }
            ctx->ctx->isEncrypt = true;
            ctx->initialized = true;
        }
        else if (flags & CIPHER_FLAG_RESET_IV) {
            if (CCCryptorReset(ctx->ctx->cryptor, iv) != kCCSuccess) {
                return false;
            }
        }

        size_t outMoved = 0;
        CCCryptorStatus status = CCCryptorUpdate(
            ctx->ctx->cryptor,
            inputData, (size_t)effectiveInputLen,
            outputData, (size_t)effectiveInputLen + kCCBlockSizeAES128,
            &outMoved
        );
        if (status != kCCSuccess) {
            return false;
        }

        *outputDataLength = (int)outMoved;
        return true;
    }

    return false;
}

bool PltDecryptMessage(PPLT_CRYPTO_CONTEXT ctx, int algorithm, int flags,
                       unsigned char replayWindowIndex,
                       unsigned int sequenceNumber,
                       unsigned char* key, int keyLength,
                       unsigned char* iv, int ivLength,
                       unsigned char* tag, int tagLength,
                       unsigned char* inputData, int inputDataLength,
                       unsigned char* outputData, int* outputDataLength) {
    if (ctx == NULL || key == NULL || iv == NULL || outputDataLength == NULL) {
        return false;
    }

    if (isReplayedMessage(ctx, algorithm, flags, replayWindowIndex, sequenceNumber)) {
        return false;
    }

    if (algorithm == ALGORITHM_AES_GCM) {
        if (tag == NULL || tagLength <= 0 || inputDataLength < 0) {
            return false;
        }
        if (!starlight_aes_gcm_decrypt(key, keyLength, iv, ivLength,
                                       tag, tagLength,
                                       inputData, inputDataLength,
                                       outputData)) {
            return false;
        }
        *outputDataLength = inputDataLength;
        ctx->initialized = true;
        recordSuccessfulAuthenticatedDecryption(ctx, flags, replayWindowIndex, sequenceNumber);
        return true;
    }

    if (algorithm == ALGORITHM_AES_CBC) {
        if (inputData == NULL || outputData == NULL || inputDataLength < 0) {
            return false;
        }

        if (flags & CIPHER_FLAG_FINISH) {
            size_t outCapacity = (size_t)ROUND_TO_PKCS7_PADDED_LEN(inputDataLength);
            size_t outMoved = 0;
            CCCryptorStatus status = CCCrypt(
                kCCDecrypt,
                kCCAlgorithmAES,
                kCCOptionPKCS7Padding,
                key, (size_t)keyLength,
                iv,
                inputData, (size_t)inputDataLength,
                outputData, outCapacity,
                &outMoved
            );
            if (status != kCCSuccess) {
                return false;
            }
            *outputDataLength = (int)outMoved;
            ctx->initialized = true;
            return true;
        }

        if (!ctx->initialized || ctx->ctx->cryptor == NULL) {
            CCCryptorStatus status = CCCryptorCreate(
                kCCDecrypt,
                kCCAlgorithmAES,
                0,
                key, (size_t)keyLength,
                iv,
                &ctx->ctx->cryptor
            );
            if (status != kCCSuccess) {
                return false;
            }
            ctx->ctx->isEncrypt = false;
            ctx->initialized = true;
        }
        else if (flags & CIPHER_FLAG_RESET_IV) {
            if (CCCryptorReset(ctx->ctx->cryptor, iv) != kCCSuccess) {
                return false;
            }
        }

        size_t outMoved = 0;
        CCCryptorStatus status = CCCryptorUpdate(
            ctx->ctx->cryptor,
            inputData, (size_t)inputDataLength,
            outputData, (size_t)inputDataLength + kCCBlockSizeAES128,
            &outMoved
        );
        if (status != kCCSuccess) {
            return false;
        }

        *outputDataLength = (int)outMoved;
        return true;
    }

    return false;
}

bool PltGenerateRandomData(unsigned char* data, int length) {
    if (data == NULL || length < 0) {
        return false;
    }
    if (length == 0) {
        return true;
    }
    return SecRandomCopyBytes(kSecRandomDefault, (size_t)length, data) == errSecSuccess;
}

void PltSecureZero(void* ptr, size_t len) {
    if (ptr == NULL || len == 0) {
        return;
    }
    memset_s(ptr, len, 0, len);
}

static void (*gLogBridge)(const char* message) = NULL;

static void moonlightLogAdapter(const char* format, ...) {
    if (gLogBridge == NULL || format == NULL) {
        return;
    }
    char buffer[1024];
    va_list args;
    va_start(args, format);
    vsnprintf(buffer, sizeof(buffer), format, args);
    va_end(args);
    gLogBridge(buffer);
}

void starlight_set_log_bridge(void (*callback)(const char* message)) {
    gLogBridge = callback;
    LiSetLoggingCallback(callback != NULL ? moonlightLogAdapter : NULL);
}

static void writeBE16(uint8_t* dst, uint16_t v) {
    dst[0] = (uint8_t)((v >> 8) & 0xFF);
    dst[1] = (uint8_t)(v & 0xFF);
}

static void writeBE32(uint8_t* dst, uint32_t v) {
    dst[0] = (uint8_t)((v >> 24) & 0xFF);
    dst[1] = (uint8_t)((v >> 16) & 0xFF);
    dst[2] = (uint8_t)((v >> 8) & 0xFF);
    dst[3] = (uint8_t)(v & 0xFF);
}

void starlight_pack_hdr_metadata(const SS_HDR_METADATA* meta,
                                 uint8_t mdcvOut[24],
                                 bool* hasMdcv,
                                 uint8_t cllOut[4],
                                 bool* hasCll) {
    *hasMdcv = false;
    *hasCll = false;
    if (meta == NULL) {
        return;
    }

    if (meta->displayPrimaries[0].x != 0 && meta->maxDisplayLuminance != 0) {
        // SMPTE ST 2086 uses G, B, R primary ordering while SS_HDR_METADATA is R, G, B.
        writeBE16(mdcvOut + 0,  meta->displayPrimaries[1].x);
        writeBE16(mdcvOut + 2,  meta->displayPrimaries[1].y);
        writeBE16(mdcvOut + 4,  meta->displayPrimaries[2].x);
        writeBE16(mdcvOut + 6,  meta->displayPrimaries[2].y);
        writeBE16(mdcvOut + 8,  meta->displayPrimaries[0].x);
        writeBE16(mdcvOut + 10, meta->displayPrimaries[0].y);
        writeBE16(mdcvOut + 12, meta->whitePoint.x);
        writeBE16(mdcvOut + 14, meta->whitePoint.y);
        writeBE32(mdcvOut + 16, (uint32_t)meta->maxDisplayLuminance * 10000U);
        writeBE32(mdcvOut + 20, (uint32_t)meta->minDisplayLuminance);
        *hasMdcv = true;
    }

    if (meta->maxContentLightLevel != 0 && meta->maxFrameAverageLightLevel != 0) {
        writeBE16(cllOut + 0, meta->maxContentLightLevel);
        writeBE16(cllOut + 2, meta->maxFrameAverageLightLevel);
        *hasCll = true;
    }
}

void starlight_make_hdr_metadata(uint16_t rx, uint16_t ry,
                                 uint16_t gx, uint16_t gy,
                                 uint16_t bx, uint16_t by,
                                 uint16_t wx, uint16_t wy,
                                 uint16_t maxDisplayLum, uint16_t minDisplayLum,
                                 uint16_t maxCll, uint16_t maxFall,
                                 SS_HDR_METADATA* outMeta) {
    if (outMeta == NULL) {
        return;
    }
    memset(outMeta, 0, sizeof(*outMeta));
    outMeta->displayPrimaries[0].x = rx;
    outMeta->displayPrimaries[0].y = ry;
    outMeta->displayPrimaries[1].x = gx;
    outMeta->displayPrimaries[1].y = gy;
    outMeta->displayPrimaries[2].x = bx;
    outMeta->displayPrimaries[2].y = by;
    outMeta->whitePoint.x = wx;
    outMeta->whitePoint.y = wy;
    outMeta->maxDisplayLuminance = maxDisplayLum;
    outMeta->minDisplayLuminance = minDisplayLum;
    outMeta->maxContentLightLevel = maxCll;
    outMeta->maxFrameAverageLightLevel = maxFall;
}
