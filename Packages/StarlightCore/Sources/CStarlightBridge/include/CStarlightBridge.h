#ifndef CSTARLIGHT_BRIDGE_H
#define CSTARLIGHT_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>
#include "../../../../../ThirdParty/moonlight-common-c/src/Limelight.h"
#include "../../../../../ThirdParty/moonlight-common-c/src/PlatformCrypto.h"

typedef bool (*starlight_aes_gcm_encrypt_fn)(const unsigned char* key, int keyLength,
                                             const unsigned char* iv, int ivLength,
                                             const unsigned char* inputData, int inputDataLength,
                                             unsigned char* outputData,
                                             unsigned char* tag, int tagLength);
typedef bool (*starlight_aes_gcm_decrypt_fn)(const unsigned char* key, int keyLength,
                                             const unsigned char* iv, int ivLength,
                                             const unsigned char* tag, int tagLength,
                                             const unsigned char* inputData, int inputDataLength,
                                             unsigned char* outputData);

void starlight_set_aes_gcm_bridge(starlight_aes_gcm_encrypt_fn encryptFn,
                                  starlight_aes_gcm_decrypt_fn decryptFn);
void starlight_set_log_bridge(void (*callback)(const char* message));
void starlight_pack_hdr_metadata(const SS_HDR_METADATA* meta,
                                 uint8_t mdcvOut[24],
                                 bool* hasMdcv,
                                 uint8_t cllOut[4],
                                 bool* hasCll);
void starlight_make_hdr_metadata(uint16_t rx, uint16_t ry,
                                 uint16_t gx, uint16_t gy,
                                 uint16_t bx, uint16_t by,
                                 uint16_t wx, uint16_t wy,
                                 uint16_t maxDisplayLum, uint16_t minDisplayLum,
                                 uint16_t maxCll, uint16_t maxFall,
                                 SS_HDR_METADATA* outMeta);

#endif
