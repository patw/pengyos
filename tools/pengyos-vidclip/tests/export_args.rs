//! ExportEngine command-construction tests (port of test_exportargs.cpp).
//!
//! These assert the *exact* ffmpeg argument list for each supported
//! codec/container pair, both seek modes, the duration flag choice, scale,
//! stream copy, and the audio filter wiring. All pure — no binary needed.

use std::path::PathBuf;

use pengyos_vidclip::export::*;

fn base() -> ExportSettings {
    ExportSettings {
        input_path: PathBuf::from("/in/src.mp4"),
        output_path: PathBuf::from("/out/clip.mp4"),
        in_ms: 1000,
        out_ms: 4000,
        ..Default::default()
    }
}

fn s(v: &str) -> String {
    v.to_string()
}

#[test]
fn encoder_name_mapping() {
    assert_eq!(video_encoder_name("h264"), s("libx264"));
    assert_eq!(video_encoder_name("hevc"), s("libx265"));
    assert_eq!(video_encoder_name("vp9"), s("libvpx-vp9"));
    assert_eq!(video_encoder_name("av1"), s("libsvtav1"));

    assert_eq!(audio_encoder_name("aac"), s("aac"));
    assert_eq!(audio_encoder_name("opus"), s("libopus"));
    assert_eq!(audio_encoder_name("pcm"), s("pcm_s16le"));
    // Unknown codes pass through unchanged.
    assert_eq!(video_encoder_name("mystery"), s("mystery"));
}

#[test]
fn fast_seek_h264_aac() {
    let st = base(); // fastSeek=true, normalize=true, crf 23, br 192
    let expected = vec![
        s("-y"),
        s("-ss"),
        s("1"),
        s("-i"),
        s("/in/src.mp4"),
        s("-t"),
        s("3"),
        s("-c:v"),
        s("libx264"),
        s("-crf"),
        s("23"),
        s("-pix_fmt"),
        s("yuv420p"),
        s("-c:a"),
        s("aac"),
        s("-b:a"),
        s("192k"),
        s("-af"),
        s("loudnorm=I=-16:TP=-1.5:LRA=11"),
        s("-movflags"),
        s("+faststart"),
        s("/out/clip.mp4"),
    ];
    assert_eq!(build_args(&st), expected);
}

#[test]
fn accurate_seek_h264_aac() {
    let mut st = base();
    st.fast_seek = false; // -ss after -i, -to with absolute end
    st.in_ms = 1500;
    st.out_ms = 4500;
    let expected = vec![
        s("-y"),
        s("-i"),
        s("/in/src.mp4"),
        s("-ss"),
        s("1.5"),
        s("-to"),
        s("4.5"),
        s("-c:v"),
        s("libx264"),
        s("-crf"),
        s("23"),
        s("-pix_fmt"),
        s("yuv420p"),
        s("-c:a"),
        s("aac"),
        s("-b:a"),
        s("192k"),
        s("-af"),
        s("loudnorm=I=-16:TP=-1.5:LRA=11"),
        s("-movflags"),
        s("+faststart"),
        s("/out/clip.mp4"),
    ];
    assert_eq!(build_args(&st), expected);
}

#[test]
fn stream_copy() {
    let mut st = base();
    st.stream_copy = true;
    st.in_ms = 2000;
    st.out_ms = 5000;
    let expected = vec![
        s("-y"),
        s("-ss"),
        s("2"),
        s("-i"),
        s("/in/src.mp4"),
        s("-t"),
        s("3"),
        s("-c"),
        s("copy"),
        s("-movflags"),
        s("+faststart"),
        s("/out/clip.mp4"),
    ];
    assert_eq!(build_args(&st), expected);
}

#[test]
fn hevc_aac_mp4() {
    let mut st = base();
    st.container = Container::Mp4;
    st.video_codec = VideoCodec::Hevc;
    st.audio_codec = AudioCodec::Aac;
    let args = build_args(&st);
    assert!(args.contains(&s("libx265")));
    assert!(args.contains(&s("aac")));
    // No scale → no -vf.
    assert!(!args.contains(&s("-vf")));
}

#[test]
fn vp9_opus_mkv() {
    let mut st = base();
    st.container = Container::Mkv;
    st.video_codec = VideoCodec::Vp9;
    st.audio_codec = AudioCodec::Opus;
    let args = build_args(&st);
    assert!(args.contains(&s("libvpx-vp9")));
    assert!(args.contains(&s("libopus")));
    // Constant quality: a bare -crf is only a cap under libvpx's default bitrate.
    let i = args.iter().position(|a| a == "-crf").unwrap();
    assert_eq!(
        &args[i..i + 10],
        &[
            s("-crf"), s("31"), s("-b:v"), s("0"),
            s("-deadline"), s("good"), s("-cpu-used"), s("4"), s("-row-mt"), s("1")
        ]
    );
    // MKV: no MP4 index flag.
    assert!(!args.contains(&s("-movflags")));
}

#[test]
fn av1_opus_mkv() {
    let mut st = base();
    st.container = Container::Mkv;
    st.video_codec = VideoCodec::Av1;
    st.audio_codec = AudioCodec::Opus;
    let args = build_args(&st);
    assert!(args.contains(&s("libsvtav1")));
    assert!(args.contains(&s("libopus")));
}

#[test]
fn mov_h264_pcm() {
    let mut st = base();
    st.container = Container::Mov;
    st.video_codec = VideoCodec::H264;
    st.audio_codec = AudioCodec::Pcm;
    st.normalize = false;
    let args = build_args(&st);
    assert!(args.contains(&s("libx264")));
    assert!(args.contains(&s("pcm_s16le")));
    // PCM has no bitrate and normalization is off → no -b:a and no -af.
    assert!(!args.contains(&s("-b:a")));
    assert!(!args.contains(&s("-af")));
}

#[test]
fn scale_down() {
    let mut st = base();
    st.scale = 0.5;
    let args = build_args(&st);
    let vf = args.iter().position(|a| a == "-vf").expect("-vf present");
    assert_eq!(
        args[vf + 1],
        s("scale=trunc(iw*0.5/2)*2:trunc(ih*0.5/2)*2")
    );
}

#[test]
fn volume_boost_chain() {
    let mut st = base();
    st.normalize = true;
    st.volume_boost_db = 3.0;
    let args = build_args(&st);
    let af = args.iter().position(|a| a == "-af").expect("-af present");
    assert_eq!(
        args[af + 1],
        s("loudnorm=I=-16:TP=-1.5:LRA=11,volume=+3dB")
    );
}

#[test]
fn normalize_off_no_filter() {
    let mut st = base();
    st.normalize = false;
    st.volume_boost_db = 0.0;
    let args = build_args(&st);
    assert!(!args.contains(&s("-af")));
}

#[test]
fn crf_and_bitrate() {
    let mut st = base();
    st.crf = 28;
    st.audio_bitrate_kbps = 128;
    st.normalize = false;
    let args = build_args(&st);
    let crf = args.iter().position(|a| a == "-crf").unwrap();
    assert_eq!(args[crf + 1], s("28"));
    let ba = args.iter().position(|a| a == "-b:a").unwrap();
    assert_eq!(args[ba + 1], s("128k"));
}

#[test]
fn default_output_path_rule() {
    let out = default_output_path(std::path::Path::new("/in/src.mp4"), Container::Mp4);
    assert_eq!(out, PathBuf::from("/in/src_clip.mp4"));
    let out = default_output_path(std::path::Path::new("/in/clip.mkv"), Container::Mkv);
    assert_eq!(out, PathBuf::from("/in/clip_clip.mkv"));
}

// --- Container/codec table + probing filter (port of ExportDialog pure statics)

#[test]
fn container_tables() {
    assert_eq!(containers(), [Container::Mp4, Container::Mov, Container::Mkv]);
    assert_eq!(
        video_codecs_for_container(Container::Mp4),
        vec![VideoCodec::H264, VideoCodec::Hevc, VideoCodec::Av1]
    );
    assert_eq!(
        video_codecs_for_container(Container::Mov),
        vec![VideoCodec::H264, VideoCodec::Hevc]
    );
    assert_eq!(
        video_codecs_for_container(Container::Mkv),
        vec![VideoCodec::Hevc, VideoCodec::Vp9, VideoCodec::Av1]
    );
    assert_eq!(
        audio_codecs_for_container(Container::Mp4),
        vec![AudioCodec::Aac]
    );
    assert_eq!(
        audio_codecs_for_container(Container::Mov),
        vec![AudioCodec::Aac, AudioCodec::Pcm]
    );
    assert_eq!(
        audio_codecs_for_container(Container::Mkv),
        vec![AudioCodec::Opus]
    );
}

#[test]
fn filter_supported_fail_open() {
    let codes = ["h264", "hevc"];
    // No probe data → keep the full list (fail open).
    assert_eq!(filter_supported(&codes, &[], true), vec!["h264", "hevc"]);
    // With data → only supported ones, in order.
    let available = vec!["libx265".to_string()];
    assert_eq!(filter_supported(&codes, &available, true), vec!["hevc"]);
    // Audio side.
    let codes = ["aac", "opus"];
    let available = vec!["libopus".to_string()];
    assert_eq!(filter_supported(&codes, &available, false), vec!["opus"]);
}

#[test]
fn codec_labels() {
    assert_eq!(codec_label("h264", true), "H.264");
    assert_eq!(codec_label("hevc", true), "H.265");
    assert_eq!(codec_label("vp9", true), "VP9");
    assert_eq!(codec_label("av1", true), "AV1");
    assert_eq!(codec_label("aac", false), "AAC");
    assert_eq!(codec_label("opus", false), "Opus");
    assert_eq!(codec_label("pcm", false), "PCM");
}

// --- loudnorm / volume / progress parsing (port of test_loudnorm + time parse)

#[test]
fn loudnorm_filter_exact() {
    assert_eq!(loudnorm_filter(), "loudnorm=I=-16:TP=-1.5:LRA=11");
}

#[test]
fn volume_filter_rules() {
    assert_eq!(volume_filter(0.0), "");
    assert_eq!(volume_filter(-2.0), "");
    assert_eq!(volume_filter(3.0), "volume=+3dB");
    assert_eq!(volume_filter(1.5), "volume=+1.5dB");
}

#[test]
fn audio_filter_chain_combos() {
    assert_eq!(audio_filter_chain(false, 0.0), "");
    assert_eq!(audio_filter_chain(true, 0.0), "loudnorm=I=-16:TP=-1.5:LRA=11");
    assert_eq!(
        audio_filter_chain(false, 6.0),
        "volume=+6dB"
    );
    assert_eq!(
        audio_filter_chain(true, 6.0),
        "loudnorm=I=-16:TP=-1.5:LRA=11,volume=+6dB"
    );
}

#[test]
fn video_filter_chain_rules() {
    assert_eq!(video_filter_chain(1.0), "");
    assert_eq!(
        video_filter_chain(0.75),
        "scale=trunc(iw*0.75/2)*2:trunc(ih*0.75/2)*2"
    );
}

#[test]
fn last_time_seconds_parsing() {
    assert_eq!(last_time_seconds(""), 0.0);
    assert_eq!(last_time_seconds("frame=  100 time=00:00:01.500 bitrate=..."), 1.5);
    // FFmpeg also uses ',' as the fractional separator.
    assert_eq!(last_time_seconds("time=00:00:02,250"), 2.25);
    // The last occurrence wins.
    assert_eq!(
        last_time_seconds("time=00:00:01.000\rtime=00:00:03.750\r"),
        3.75
    );
    // Hours roll up.
    assert_eq!(last_time_seconds("time=01:00:00.000"), 3600.0);
    // 1- and 2-digit fractions pad to 3.
    assert_eq!(last_time_seconds("time=00:00:00.5"), 0.5);
    assert_eq!(last_time_seconds("time=00:00:00.25"), 0.25);
    // No false positive on a word ending in "time".
    assert_eq!(last_time_seconds("runtime=00:00:09.000"), 0.0);
}
// --- GPU encoders ---------------------------------------------------------------

#[test]
fn encoder_for_each_accel() {
    assert_eq!(encoder_for(VideoCodec::H264, Accel::Software), Some(s("libx264")));
    assert_eq!(encoder_for(VideoCodec::Hevc, Accel::Nvenc), Some(s("hevc_nvenc")));
    assert_eq!(encoder_for(VideoCodec::Av1, Accel::Nvenc), Some(s("av1_nvenc")));
    // NVENC has no VP9 encoder.
    assert_eq!(encoder_for(VideoCodec::Vp9, Accel::Nvenc), None);
    assert_eq!(encoder_for(VideoCodec::Vp9, Accel::Vaapi), Some(s("vp9_vaapi")));
    assert_eq!(hw_candidates().len(), 7);
}

#[test]
fn nvenc_h264_args() {
    let mut st = base();
    st.accel = Accel::Nvenc;
    st.crf = 20;
    let expected = vec![
        s("-y"),
        s("-ss"),
        s("1"),
        s("-i"),
        s("/in/src.mp4"),
        s("-t"),
        s("3"),
        s("-c:v"),
        s("h264_nvenc"),
        s("-preset"),
        s("p5"),
        s("-rc"),
        s("vbr"),
        s("-b:v"),
        s("0"),
        s("-cq"),
        s("20"),
        s("-pix_fmt"),
        s("yuv420p"),
        s("-c:a"),
        s("aac"),
        s("-b:a"),
        s("192k"),
        s("-af"),
        s("loudnorm=I=-16:TP=-1.5:LRA=11"),
        s("-movflags"),
        s("+faststart"),
        s("/out/clip.mp4"),
    ];
    assert_eq!(build_args(&st), expected);
}

#[test]
fn vaapi_hevc_args_upload_after_scale() {
    let mut st = base();
    st.accel = Accel::Vaapi;
    st.video_codec = VideoCodec::Hevc;
    st.scale = 0.5;
    let args = build_args(&st);
    // The device is a global option, before the input.
    assert_eq!(&args[1..3], &[s("-vaapi_device"), s(VAAPI_DEVICE)]);
    let i = args.iter().position(|a| a == "-c:v").unwrap();
    assert_eq!(
        &args[i..i + 6],
        &[s("-c:v"), s("hevc_vaapi"), s("-rc_mode"), s("CQP"), s("-qp"), s("26")]
    );
    let vf = args.iter().position(|a| a == "-vf").unwrap();
    assert_eq!(args[vf + 1], "scale=trunc(iw*0.5/2)*2:trunc(ih*0.5/2)*2,format=nv12,hwupload");
    // VA-API takes nv12 surfaces: no software -pix_fmt.
    assert!(!args.contains(&s("-pix_fmt")));
}

#[test]
fn vaapi_av1_quality_is_a_qindex() {
    assert_eq!(hw_quality(VideoCodec::Av1, Accel::Vaapi, 23), 92);
    assert_eq!(hw_quality(VideoCodec::Av1, Accel::Vaapi, 63), 252);
    // VA-API H.264/H.265 constant QP: CRF + 3 (measured on Intel and AMD).
    assert_eq!(hw_quality(VideoCodec::H264, Accel::Vaapi, 23), 26);
    assert_eq!(hw_quality(VideoCodec::Hevc, Accel::Vaapi, 50), 51);
    assert_eq!(hw_quality(VideoCodec::H264, Accel::Nvenc, 23), 23);
    assert_eq!(hw_quality(VideoCodec::H264, Accel::Nvenc, 70), 51);
}

#[test]
fn gpu_without_an_encoder_falls_back_to_cpu() {
    let mut st = base();
    st.container = Container::Mkv;
    st.video_codec = VideoCodec::Vp9;
    st.accel = Accel::Nvenc; // no vp9_nvenc
    let args = build_args(&st);
    assert!(args.contains(&s("libvpx-vp9")));
    assert!(!args.iter().any(|a| a.contains("nvenc")));
}

#[test]
fn stream_copy_ignores_the_gpu() {
    let mut st = base();
    st.stream_copy = true;
    st.accel = Accel::Vaapi;
    let args = build_args(&st);
    assert!(!args.contains(&s("-vaapi_device")));
    assert!(args.contains(&s("copy")));
}

#[test]
fn hw_probe_encodes_one_frame() {
    let a = hw_probe_args("av1_vaapi");
    assert!(a.windows(2).any(|w| w == [s("-vaapi_device"), s(VAAPI_DEVICE)]));
    assert!(a.windows(2).any(|w| w == [s("-frames:v"), s("1")]));
    assert!(a.windows(2).any(|w| w == [s("-vf"), s("format=nv12,hwupload")]));
    assert_eq!(&a[a.len() - 5..], &[s("-c:v"), s("av1_vaapi"), s("-f"), s("null"), s("-")]);
    let n = hw_probe_args("h264_nvenc");
    assert!(!n.contains(&s("-vaapi_device")));
    assert!(!n.contains(&s("-vf")));
}

#[test]
fn accels_only_for_probed_encoders() {
    let working = vec![s("h264_nvenc"), s("h264_vaapi"), s("hevc_vaapi")];
    assert_eq!(accels_for(VideoCodec::H264, &working), vec![Accel::Nvenc, Accel::Vaapi]);
    assert_eq!(accels_for(VideoCodec::Hevc, &working), vec![Accel::Vaapi]);
    assert!(accels_for(VideoCodec::Av1, &working).is_empty());
    assert!(accels_for(VideoCodec::H264, &[]).is_empty());
}

#[test]
fn stderr_error_text_keeps_the_failure() {
    // A short failure (well under the 8 KB window) must survive: the bug was
    // an empty message and a bare exit code.
    let err = "Unknown encoder 'libx264'\n";
    assert_eq!(stderr_error_text(err), "Unknown encoder 'libx264'");
    let noisy = "frame=  10 fps=0.0 q=28.0 size=0kB time=00:00:00.33\rframe=  20 fps=0.0\r[vost#0:0] Error while opening encoder\nConversion failed!\n";
    assert_eq!(stderr_error_text(noisy), "[vost#0:0] Error while opening encoder\nConversion failed!");
    assert_eq!(stderr_error_text(""), "");
}

#[test]
fn software_crf_maps_onto_each_scale() {
    assert_eq!(software_crf(VideoCodec::H264, 23), 23);
    assert_eq!(software_crf(VideoCodec::Hevc, 23), 23);
    assert_eq!(software_crf(VideoCodec::Av1, 23), 35);
    assert_eq!(software_crf(VideoCodec::Vp9, 23), 31);
    assert_eq!(software_crf(VideoCodec::Av1, 51), 63);
    assert_eq!(software_crf(VideoCodec::Vp9, 0), 8);
    // The AV1 export carries the mapped value.
    let mut st = ExportSettings {
        input_path: "/in/a.mp4".into(),
        output_path: "/out/b.mp4".into(),
        in_ms: 0,
        out_ms: 1000,
        ..Default::default()
    };
    st.video_codec = VideoCodec::Av1;
    let a = build_args(&st);
    let i = a.iter().position(|x| x == "-crf").unwrap();
    assert_eq!(a[i + 1], "35");
}

// --- Trim (cut out the middle) ---------------------------------------------------

#[test]
fn add_cut_sorts_and_merges() {
    let c = add_cut(&[], 5000, 8000);
    let c = add_cut(&c, 1000, 2000);
    assert_eq!(c, vec![(1000, 2000), (5000, 8000)]);
    // Overlapping and touching cuts merge.
    assert_eq!(add_cut(&c, 7000, 9000), vec![(1000, 2000), (5000, 9000)]);
    assert_eq!(add_cut(&c, 2000, 5000), vec![(1000, 8000)]);
    // An empty range changes nothing.
    assert_eq!(add_cut(&c, 3000, 3000), c);
}

#[test]
fn kept_segments_clip_the_cuts_to_the_range() {
    let cuts = [(2000, 4000), (6000, 7000), (20000, 30000)];
    assert_eq!(kept_segments(0, 10000, &cuts), vec![(0, 2000), (4000, 6000), (7000, 10000)]);
    // A cut over IN or OUT just moves that end.
    assert_eq!(kept_segments(3000, 6500, &cuts), vec![(4000, 6000)]);
    assert_eq!(kept_segments(2000, 4000, &cuts), vec![]);
    assert_eq!(kept_duration_ms(0, 10000, &cuts), 7000);
    assert_eq!(cut_at(&cuts, 6500), Some((6000, 7000)));
    assert_eq!(cut_at(&cuts, 7000), None);
}

#[test]
fn middle_cut_adds_select_filters_before_scale_and_audio() {
    let mut st = base();
    st.in_ms = 10000;
    st.out_ms = 40000;
    st.scale = 0.5;
    st.cuts = vec![(20000, 25000)];
    let args = build_args(&st);
    // The seek still covers IN..OUT (input seek: filter time 0 = IN).
    let ss = args.iter().position(|a| a == "-ss").unwrap();
    assert_eq!(args[ss + 1], "10");
    let t = args.iter().position(|a| a == "-t").unwrap();
    assert_eq!(args[t + 1], "30");
    let vf = &args[args.iter().position(|a| a == "-vf").unwrap() + 1];
    assert_eq!(
        vf,
        "select='between(t,0,10)+between(t,15,30)',setpts='PTS-(gte(T,15)*5)/TB',\
         scale=trunc(iw*0.5/2)*2:trunc(ih*0.5/2)*2"
    );
    let af = &args[args.iter().position(|a| a == "-af").unwrap() + 1];
    assert!(af.starts_with("aselect='between(t,0,10)+between(t,15,30)',asetpts='PTS-(gte(T,15)*5)/TB',loudnorm"), "{af}");
}

#[test]
fn two_cuts_accumulate_the_shift() {
    let segs = [(0, 1000), (2000, 3000), (5000, 6000)];
    let (v, _) = cut_filters(&segs, 0).unwrap();
    assert_eq!(
        v,
        "select='between(t,0,1)+between(t,2,3)+between(t,5,6)',setpts='PTS-(gte(T,2)*1+gte(T,5)*2)/TB'"
    );
    assert!(cut_filters(&[(0, 1000)], 0).is_none());
}

#[test]
fn end_cuts_only_move_the_seek() {
    let mut st = base();
    st.in_ms = 0;
    st.out_ms = 10000;
    st.cuts = vec![(0, 2000), (9000, 12000)];
    let args = build_args(&st);
    let ss = args.iter().position(|a| a == "-ss").unwrap();
    assert_eq!(args[ss + 1], "2");
    let t = args.iter().position(|a| a == "-t").unwrap();
    assert_eq!(args[t + 1], "7");
    assert!(!args.iter().any(|a| a.contains("select")));
}

#[test]
fn copy_refuses_a_middle_cut_but_not_an_end_cut() {
    let mut st = base();
    st.in_ms = 0;
    st.out_ms = 10000;
    st.stream_copy = true;
    st.cuts = vec![(0, 2000)];
    assert!(check_cuts(&st).is_ok());
    st.cuts = vec![(4000, 5000)];
    assert!(check_cuts(&st).unwrap_err().contains("Copy"));
    st.stream_copy = false;
    assert!(check_cuts(&st).is_ok());
    st.cuts = vec![(0, 10000)];
    assert!(check_cuts(&st).unwrap_err().contains("Nothing left"));
}
