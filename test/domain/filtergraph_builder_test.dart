import 'package:cutkel/domain/ffmpeg/ffmpeg_filtergraph_builder.dart';
import 'package:cutkel/domain/models/aspect_ratio_preset.dart';
import 'package:cutkel/domain/models/audio_clip.dart';
import 'package:cutkel/domain/models/export_settings.dart';
import 'package:cutkel/domain/models/media_asset.dart';
import 'package:cutkel/domain/models/project.dart';
import 'package:cutkel/domain/models/text_clip.dart';
import 'package:cutkel/domain/models/video_clip.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('builds valid filtergraph for mixed video/image/audio/text export', () {
    const textClip = TextClip(
      id: 't1',
      timelineStartMs: 500,
      durationMs: 2500,
      text: "Hello: 100% 'Cutkel'",
    );
    const project = CutkelProject(
      id: 'p1',
      name: 'Demo',
      createdAtMs: 1,
      updatedAtMs: 1,
      aspectRatio: AspectRatioPreset.portrait9x16,
      assets: <MediaAsset>[
        MediaAsset(
          id: 'v_asset',
          type: MediaAssetType.video,
          path: r'C:\My Videos\sample clip.mp4',
          displayName: 'sample clip.mp4',
          durationMs: 8000,
          hasAudio: true,
        ),
        MediaAsset(
          id: 'i_asset',
          type: MediaAssetType.image,
          path: r'C:\My Videos\card.png',
          displayName: 'card.png',
          durationMs: 5000,
        ),
        MediaAsset(
          id: 'a_asset',
          type: MediaAssetType.audio,
          path: r'C:\My Videos\voice.wav',
          displayName: 'voice.wav',
          durationMs: 6000,
          hasAudio: true,
        ),
      ],
      videoClips: <VideoClip>[
        VideoClip(
          id: 'vc1',
          assetId: 'v_asset',
          sourceInMs: 1000,
          sourceOutMs: 5000,
          speed: 0.25,
          volume: 1.8,
        ),
        VideoClip(
          id: 'vc2',
          assetId: 'i_asset',
          sourceInMs: 0,
          sourceOutMs: 3000,
        ),
      ],
      audioClips: <AudioClip>[
        AudioClip(
          id: 'ac1',
          assetId: 'a_asset',
          timelineStartMs: 1500,
          sourceInMs: 0,
          sourceOutMs: 4000,
          speed: 4.0,
          volume: 1.5,
        ),
      ],
      textClips: <TextClip>[textClip],
    );

    final plan = FfmpegFiltergraphBuilder.build(
      project: project,
      settings: const ExportSettings(
        resolution: ExportResolution.fhd1080,
        fps: 60,
      ),
      textOverlays: const <RasterizedTextOverlay>[
        RasterizedTextOverlay(
          clip: textClip,
          pngPath: r'C:\tmp\text_0.png',
        ),
      ],
    );

    expect(plan.outputWidth, 1080);
    expect(plan.outputHeight, 1920);
    expect(plan.fps, 60);
    expect(plan.totalDurationMs, 19000); // 4000/0.25 + 3000

    final script = plan.filterComplexScript;
    expect(script, contains('atempo=0.5,atempo=0.5'));
    expect(script, contains('atempo=2,atempo=2'));
    expect(script, contains('alimiter=limit=0.95'));
    expect(script, contains('anullsrc=r=48000:cl=stereo'));
    expect(script, contains('concat=n=2:v=1:a=1'));
    expect(script, contains('normalize=0'));
    expect(script, contains("overlay=0:0:enable='between(t,0.500,3.000)'"));

    final args = plan.buildCliArgs(
      filterScriptPath: r'C:\tmp\filtergraph.txt',
      tempOutputPath: r'C:\tmp\out.part.mp4',
    );
    expect(args, contains('-/filter_complex'));
    expect(args, contains('libx264'));
    expect(args, contains('+faststart'));
  });
}
