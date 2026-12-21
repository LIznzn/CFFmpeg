import CFFmpeg
import libsmb2

let version = String(cString: av_version_info())
precondition(version == CommandLine.arguments[1], "Unexpected FFmpeg runtime: \(version)")
precondition(avdevice_version() > 0 && swscale_version() > 0 && swresample_version() > 0)
precondition(av_hwdevice_find_type_by_name("videotoolbox") == AV_HWDEVICE_TYPE_VIDEOTOOLBOX)
precondition(avio_find_protocol_name("https://example.invalid/video.mp4") != nil)

for codec in [AV_CODEC_ID_H264, AV_CODEC_ID_HEVC, AV_CODEC_ID_AAC, AV_CODEC_ID_TRUEHD,
              AV_CODEC_ID_ASS, AV_CODEC_ID_SUBRIP, AV_CODEC_ID_HDMV_PGS_SUBTITLE] {
    precondition(avcodec_find_decoder(codec) != nil, "Missing decoder: \(codec)")
}
for codec in [AV_CODEC_ID_PCM_S16LE, AV_CODEC_ID_AAC] {
    precondition(avcodec_find_encoder(codec) != nil, "Missing encoder: \(codec)")
}
for muxer in ["hls", "mp4", "matroska"] {
    precondition(av_guess_format(muxer, nil, nil) != nil, "Missing muxer: \(muxer)")
}
if version == "9.1" {
    precondition(av_bsf_get_by_name("dovi_split") != nil)
}

// Both FFmpeg and the direct libass shim must resolve from the packaged archive.
precondition(avfilter_get_by_name("ass") != nil)
guard let renderer = sp_ass_context_create(320, 180, nil, nil, 1) else {
    fatalError("Cannot initialize the libass overlay renderer")
}
sp_ass_context_free(renderer)
print("CFFmpeg \(version) playback capability checks passed")

precondition(avio_find_protocol_name("libcurl:https://example.invalid/video.mp4") != nil)
guard let smb = smb2_init_context() else { fatalError("libsmb2 context initialization failed") }
precondition(sp_smb2_out_count(smb) == 0 && sp_smb2_wait_count(smb) == 0)
smb2_destroy_context(smb)

precondition(sp_curl_global_init() == 0)
let curl = sp_curl_version_info()!.pointee
let tls = String(cString: curl.ssl_version)
print("libcurl \(String(cString: curl.version)), TLS: \(tls)")
precondition(tls.hasPrefix("AWS-LC/"), "Unexpected TLS backend: \(tls)")
func strings(_ list: UnsafePointer<UnsafePointer<CChar>?>) -> Set<String> {
    var result = Set<String>()
    var index = 0
    while let value = list[index] {
        result.insert(String(cString: value))
        index += 1
    }
    return result
}
precondition(strings(curl.feature_names).contains("AppleSecTrust"))
precondition(strings(curl.protocols).isSuperset(of: ["http", "https", "ftp", "ftps"]))
func checkTLS(_ url: String, expect: CURLcode) {
    var response = sp_curl_perform(url, nil, nil, SPCurlTransferKindSize, nil, 0, 0, 30, 0, 1)
    defer { sp_curl_response_free(&response) }
    precondition(response.resultCode == Int32(expect.rawValue), "Unexpected TLS result: \(response.resultCode) for \(url)")
}
checkTLS("https://curl.se/", expect: CURLE_OK)
checkTLS("https://localhost:9443/", expect: CURLE_PEER_FAILED_VERIFICATION)
print("libsmb2 and libcurl AWS-LC + Apple SecTrust checks passed")
