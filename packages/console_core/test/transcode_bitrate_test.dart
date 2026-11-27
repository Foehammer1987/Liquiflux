import 'package:console_core/console_core.dart';
import 'package:test/test.dart';

void main() {
  final original = qualityFor(0), q8 = qualityFor(8000), q20 = qualityFor(20000);

  test('at Original, a transcode asks for no more than the file needs', () {
    // The Tautulli case: a 3.4 Mbps H.264 film went out at about 7.6 Mbps.
    expect(transcodeBitrateKbps(quality: original, sourceVideoKbps: 3400, sourceCodec: 'h264'), 3400);
    // HEVC gets room, since H.264 needs more bits for the same picture.
    expect(transcodeBitrateKbps(quality: original, sourceVideoKbps: 2800, sourceKbps: 3300, sourceCodec: 'hevc'), 4200);
    // Without the video track's own figure, the whole file's bitrate stands in.
    expect(transcodeBitrateKbps(quality: original, sourceKbps: 3300, sourceCodec: 'hevc'), 4950);
  });

  test('never above the quality picked, nor Original\'s 20 Mbps', () {
    expect(transcodeBitrateKbps(quality: original, sourceVideoKbps: 40000, sourceCodec: 'hevc'), originalTranscodeKbps);
    expect(transcodeBitrateKbps(quality: q8, sourceVideoKbps: 12000, sourceCodec: 'h264'), 8000);
    expect(transcodeBitrateKbps(quality: q20, sourceVideoKbps: 4000, sourceCodec: 'h264'), 4000);
  });

  test('unknown source keeps the ceiling; tiny files keep a usable floor', () {
    expect(transcodeBitrateKbps(quality: original), originalTranscodeKbps);
    expect(transcodeBitrateKbps(quality: q8, sourceVideoKbps: 0), 8000);
    expect(transcodeBitrateKbps(quality: original, sourceVideoKbps: 600, sourceCodec: 'mpeg4'), minTranscodeKbps);
  });

  test('sound-only conversion at Original still copies the picture', () {
    expect(transcodeBitrateKbps(quality: original, pictureAsIs: true, sourceVideoKbps: 3000), 200000);
  });
}
