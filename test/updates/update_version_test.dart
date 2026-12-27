import 'package:flutify_app/models/update_release.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  int cmp(String a, String b) =>
      UpdateVersion.parse(a)!.compareTo(UpdateVersion.parse(b)!).sign;

  test('两段式与三段式 tag 按同一规则排序', () {
    const ordered = [
      'v0.07',
      'v0.14-beta',
      'v0.14',
      'v0.15',
      'v0.16',
      'v0.16.1',
      'v0.17-rc1',
      'v0.17',
      'v1.0',
      'v1.0.1',
    ];
    for (var i = 0; i < ordered.length; i++) {
      for (var j = 0; j < ordered.length; j++) {
        expect(
          cmp(ordered[i], ordered[j]),
          (i - j).sign,
          reason: '${ordered[i]} vs ${ordered[j]}',
        );
      }
    }
  });

  test('v0.16 与 v0.16.0 相同', () {
    expect(cmp('v0.16', 'v0.16.0'), 0);
  });

  test('parses Flutify+ pre-release and release tags', () {
    final pre13 = UpdateVersion.parse('v1.0.13-plus-pre')!;
    final pre14 = UpdateVersion.parse('v1.0.14-plus-pre')!;
    final rel14 = UpdateVersion.parse('v1.0.14-plus')!;

    expect(pre13.channel, UpdateChannel.beta);
    expect(pre14.channel, UpdateChannel.beta);
    expect(rel14.channel, UpdateChannel.release);
    expect(pre14.isUpgradeFrom(pre13), isTrue);
    expect(pre13.isUpgradeFrom(pre14), isFalse);
    expect(rel14.isUpgradeFrom(pre13), isTrue);
  });
}
