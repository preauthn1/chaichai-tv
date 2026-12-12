import 'package:chaichai_tv/data/extra/update.dart';
import 'package:flutter_test/flutter_test.dart';

const base = 'https://github.com/o/r/releases/download/rolling';
final sha = 'a' * 64;

void main() {
  test('newer build for this ABI yields a pinned same-release URL and hash', () {
    final m = {
      'versionCode': 130,
      'versionName': '0.1.0',
      'notes': ' fix relay ',
      'apks': {
        'arm64-v8a': {'name': 'ChaiChaiTV-arm64-v8a-abc.apk', 'sha256': sha.toUpperCase(), 'size': 42},
        'armeabi-v7a': {'name': 'ChaiChaiTV-armeabi-v7a-abc.apk', 'sha256': sha, 'size': 41},
      },
    };
    final u = parseUpdateManifest(m, baseUrl: base, abi: 'arm64-v8a', currentBuild: 123)!;
    expect(u.apkUrl, '$base/ChaiChaiTV-arm64-v8a-abc.apk');
    expect(u.sha256, sha);
    expect(u.notes, 'fix relay');
    expect(u.label, '0.1.0（构建 130）');
    expect(parseUpdateManifest(m, baseUrl: base, abi: 'armeabi-v7a', currentBuild: 1)!.apkUrl, endsWith('armeabi-v7a-abc.apk'));
  });

  test('same or older build is not an update', () {
    final m = {'versionCode': 123, 'apks': {}};
    expect(parseUpdateManifest(m, baseUrl: base, abi: 'arm64-v8a', currentBuild: 123), isNull);
    expect(parseUpdateManifest(m, baseUrl: base, abi: 'arm64-v8a', currentBuild: 200), isNull);
  });

  test('manifest cannot redirect the download or skip the hash', () {
    for (final bad in [
      {'name': 'https://evil.example/x.apk', 'sha256': sha},
      {'name': '../x.apk', 'sha256': sha},
      {'name': 'x.apk', 'sha256': 'nothex'},
      {'name': 'x.apk'},
    ]) {
      final u = parseUpdateManifest(
        {
          'versionCode': 9,
          'apks': {'arm64-v8a': bad},
        },
        baseUrl: base,
        abi: 'arm64-v8a',
        currentBuild: 1,
      )!;
      expect(u.apkUrl, isNull, reason: '$bad');
    }
    // Missing ABI: an update exists but there is nothing installable for this device.
    expect(parseUpdateManifest({'versionCode': 9, 'apks': {}}, baseUrl: base, abi: 'x86_64', currentBuild: 1)!.apkUrl, isNull);
  });
}
