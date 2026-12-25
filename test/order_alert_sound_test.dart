import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pelines_admin_app/features/orders/data/order_alert_sound.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.pelines.admin/order_alert_sound');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'play and immediate stop use the same native channel; dispose stops',
    () async {
      final calls = <String>[];
      final arguments = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        arguments.add(call.arguments);
        return call.method == 'play' ? {'status': 'started'} : null;
      });
      final sound = AssetOrderAlertSound();
      expect(await sound.play(soundCount: 3), OrderSoundResult.started);
      await sound.stop();
      await sound.dispose();
      expect(calls, ['play', 'stop', 'stop']);
      expect(arguments, [
        {'soundCount': 3},
        null,
        null,
      ]);
    },
  );

  test(
    'reports native skip and failure reasons and sends a test flag',
    () async {
      final sound = AssetOrderAlertSound();
      for (final (status, reason, expected) in [
        ('skipped', 'interrupted', OrderSoundStatus.skipped),
        ('failed', 'asset', OrderSoundStatus.failed),
      ]) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.arguments, {'soundCount': 1, 'test': true});
          return {'status': status, 'reason': reason};
        });
        final result = await sound.play(test: true);
        expect(result.status, expected);
        expect(result.reason, reason);
      }
    },
  );

  test('confirmed order sends one accepted playback request', () async {
    var plays = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'play');
      expect(call.arguments, {'soundCount': 1, 'accepted': true});
      plays++;
      return {'status': 'started'};
    });
    expect(
      await AssetOrderAlertSound().play(accepted: true),
      OrderSoundResult.started,
    );
    expect(plays, 1);
  });

  testWidgets(
    'an unanswered play reports a timeout and later alerts can play',
    (tester) async {
      final missingReply = Completer<Map<String, String>>();
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (_) async {
        if (++calls == 1) return missingReply.future;
        return {'status': 'started'};
      });
      final sound = AssetOrderAlertSound();
      final first = sound.play(test: true);
      await tester.pump(const Duration(seconds: 5));
      final result = await first;
      expect(result.status, OrderSoundStatus.failed);
      expect(result.reason, 'timeout');
      expect(result.retryable, isFalse);
      expect(await sound.play(), OrderSoundResult.started);
      expect(calls, 2);
      missingReply.complete({'status': 'started'});
      await tester.pump();
    },
  );

  test('native failure or unsupported platform never blocks UI', () async {
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'unavailable');
    });
    final sound = AssetOrderAlertSound();
    expect(await sound.play(), OrderSoundResult.unavailable);
    await expectLater(sound.stop(), throwsA(isA<PlatformException>()));
    await sound.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    expect(await sound.play(), OrderSoundResult.unavailable);
    await sound.dispose();
  });
}
