import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_ski_coach/keep_awake.dart';

void main() {
  late List<bool> calls;
  setUp(() {
    calls = [];
    KeepAwake.platform = (on) async => calls.add(on);
  });

  test('screen stays on until the last import ends', () async {
    final first = KeepAwake.during(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    final second = KeepAwake.during(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await second;
    expect(KeepAwake.active, isTrue);
    await first;
    expect(KeepAwake.active, isFalse);
    expect(calls, [true, false]);
  });

  test('a failed import releases the screen too', () async {
    await expectLater(
      KeepAwake.during<void>(() async => throw StateError('Garmin weg')),
      throwsStateError,
    );
    expect(calls, [true, false]);
    expect(KeepAwake.active, isFalse);
  });

  test('a missing platform never stops the import', () async {
    KeepAwake.platform = (_) async => throw MissingPluginException();
    expect(await KeepAwake.during(() async => 7), 7);
  });
}
