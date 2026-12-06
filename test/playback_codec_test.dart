import 'package:chaichai_tv/data/emby/models.dart';
import 'package:chaichai_tv/data/store/memory_store.dart';
import 'package:chaichai_tv/data/store/settings.dart';
import 'package:chaichai_tv/features/player/playback.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

MediaSource _src() => MediaSource({
  'Id': 's',
  'MediaStreams': [
    {'Type': 'Video', 'Index': 0, 'Codec': 'hevc', 'Width': 3840, 'Height': 2160},
    {'Type': 'Audio', 'Index': 1, 'Codec': 'truehd', 'Language': 'eng', 'IsDefault': true, 'DisplayTitle': 'TrueHD Atmos 7.1'},
    {'Type': 'Audio', 'Index': 2, 'Codec': 'ac3', 'Language': 'eng', 'DisplayTitle': 'AC3 5.1'},
    {'Type': 'Subtitle', 'Index': 3, 'Codec': 'PGSSUB', 'Language': 'chi', 'DisplayTitle': '中文 PGS'},
    {'Type': 'Subtitle', 'Index': 4, 'Codec': 'subrip', 'Language': 'chi', 'DisplayTitle': '简体'},
  ],
});

void main() {
  test('4K remux: avoid TrueHD and PGS the bundled player cannot decode', () async {
    SharedPreferences.setMockInitialValues({});
    final box = MemorySecretBox();
    final s = await Settings.load(box);
    final mem = MemoryStore(s);
    await s.set('prio.audioLang', 'eng');
    await s.set('prio.subtitleLang', 'chi');
    final a = pickAudio(_src(), s, mem, 'srv', 'g');
    expect(a?.codec, 'ac3');
    expect(pickSubtitle(_src(), s, mem, 'srv', 'g', a)?.codec, 'subrip');
    expect((deviceProfile()['DirectPlayProfiles'] as List).first['AudioCodec'], isNot(contains('truehd')));
    // With passthrough the receiver decodes TrueHD, so keep the default track.
    await s.set('decoder.audioPassthrough', true);
    expect(pickAudio(_src(), s, mem, 'srv', 'g')?.codec, 'truehd');
    expect((deviceProfile(passthrough: true)['DirectPlayProfiles'] as List).first['AudioCodec'], contains('truehd'));
  });
}
