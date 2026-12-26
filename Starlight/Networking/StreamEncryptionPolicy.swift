import Foundation

enum StreamEncryptionPolicy {
    static let audioOnly = Int32(ENCFLG_AUDIO)
    static let audioAndVideo = Int32(ENCFLG_AUDIO | ENCFLG_VIDEO)

    // video is encrypted only off the lan; the per-packet decrypt on local streams hasn't been measured on the phone
    static func flags(network: StreamNetworkProfile, hostAddress: String) -> Int32 {
        isRemote(network: network, hostAddress: hostAddress) ? audioAndVideo : audioOnly
    }

    static func isRemote(network: StreamNetworkProfile, hostAddress: String) -> Bool {
        if network.streamingRemotely == Int32(STREAM_CFG_REMOTE) { return true }
        return !HostAddress(address: hostAddress, port: 0).isLocal
    }
}
