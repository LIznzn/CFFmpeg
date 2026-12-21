import CFFmpeg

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
