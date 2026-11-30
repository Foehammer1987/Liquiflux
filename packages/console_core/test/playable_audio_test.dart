import 'package:console_core/console_core.dart';
import 'package:test/test.dart';

void main() {
  PlexStream a(int id, String codec, {int channels = 6, String? lang = 'eng', String? title}) =>
      PlexStream(streamType: 2, id: id, codec: codec, channels: channels, languageCode: lang, title: title);
  bool noTrueHd(String? c) => c != 'truehd' && c != 'mlp';

  group('playableAudio (issue #75)', () {
    test('Yellowstone: TrueHD 5.1 with an AC3 5.1 beside it starts with the AC3', () {
      final truehd = a(1, 'truehd'), ac3 = a(2, 'ac3');
      expect(playableAudio([truehd, ac3], truehd, noTrueHd), same(ac3));
    });

    test('a track that plays is kept, and so is one with nothing to swap to', () {
      final truehd = a(1, 'truehd'), ac3 = a(2, 'ac3');
      expect(playableAudio([truehd, ac3], ac3, noTrueHd), same(ac3));
      expect(playableAudio([truehd], truehd, noTrueHd), same(truehd));
      expect(playableAudio([truehd], null, noTrueHd), isNull);
    });

    test('never another language', () {
      final truehd = a(1, 'truehd'), spa = a(2, 'ac3', lang: 'spa');
      expect(playableAudio([truehd, spa], truehd, noTrueHd), same(truehd));
      // fra and fre are the same language.
      final fr = a(3, 'truehd', lang: 'fra'), fre = a(4, 'eac3', lang: 'fre');
      expect(playableAudio([fr, fre], fr, noTrueHd), same(fre));
    });

    test('not down to stereo from surround, and not a commentary', () {
      final truehd = a(1, 'truehd', channels: 8);
      final stereo = a(2, 'aac', channels: 2), comm = a(3, 'ac3', title: 'Director\'s Commentary');
      expect(playableAudio([truehd, stereo, comm], truehd, noTrueHd), same(truehd));
      // 7.1 TrueHD takes a 5.1 track; the most channels first.
      final ac3 = a(4, 'ac3'), eac3 = a(5, 'eac3', channels: 8);
      expect(playableAudio([truehd, stereo, ac3], truehd, noTrueHd), same(ac3));
      expect(playableAudio([truehd, ac3, eac3], truehd, noTrueHd), same(eac3));
    });

    test('a show\'s saved choice is a language, and the swap keeps it', () {
      final truehd = a(1, 'truehd'), ac3 = a(2, 'ac3'), spa = a(3, 'ac3', lang: 'spa');
      final streams = [PlexStream(streamType: 2, id: 1, codec: 'truehd', channels: 6, languageCode: 'eng', selected: true), ac3, spa];
      final picked = pickTracks(streams, remembered: const TrackChoice(audio: 'eng'));
      expect(picked.audio?.id, truehd.id);
      final sound = playableAudio(streams, picked.audio, noTrueHd);
      expect(sound, same(ac3));
      expect(TrackChoice.of(sound, null), TrackChoice.of(picked.audio, null), reason: 'nothing new to save');
    });

    test('equal tracks keep the file\'s order', () {
      final truehd = a(1, 'truehd'), first = a(2, 'ac3'), second = a(3, 'eac3');
      expect(playableAudio([truehd, first, second], truehd, noTrueHd), same(first));
    });
  });
}
