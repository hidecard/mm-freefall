import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/screen_capture.dart';
import 'package:mm_freefall/models/screen_frame.dart';

ScreenFrame frame() => ScreenFrame(
  pngBytes: Uint8List.fromList([137, 80, 78, 71]),
  width: 1080,
  height: 2400,
  source: 'android',
);

void main() {
  group('ScreenAttachState', () {
    test('send toggle defaults OFF, attach alone never sends', () {
      final state = ScreenAttachState();
      expect(state.sendEnabled, isFalse);
      expect(state.consentGiven, isFalse);
      state.attach(frame());
      expect(state.hasFrame, isTrue);
      expect(state.willSend, isFalse);
    });

    test('willSend only when toggle on AND frame attached', () {
      final state = ScreenAttachState(sendEnabled: true);
      expect(state.willSend, isFalse);
      state.attach(frame());
      expect(state.willSend, isTrue);
      state.detach();
      expect(state.willSend, isFalse);
    });

    test('sent frame is consumed (one-shot)', () {
      final state = ScreenAttachState(sendEnabled: true)..attach(frame());
      state.consumeSentFrame();
      expect(state.hasFrame, isFalse);
      expect(state.willSend, isFalse);
    });
  });

  group('parsing', () {
    test('brain response {png_base64,width,height,format}', () {
      final parsed = ScreenCapture.parseBrainResponse({
        'png_base64': base64Encode([1, 2, 3]),
        'width': 1280,
        'height': 720,
        'format': 'png',
      });
      expect(parsed.pngBytes, [1, 2, 3]);
      expect(parsed.sizeLabel, '1280×720');
      expect(parsed.source, 'brain');
    });

    test('brain response without image is a plain error', () {
      expect(
        () => ScreenCapture.parseBrainResponse({'width': 1, 'height': 1}),
        throwsA(isA<ScreenCaptureException>()),
      );
      expect(
        () => ScreenCapture.parseBrainResponse({
          'png_base64': '!!!not-base64!!!',
        }),
        throwsA(isA<ScreenCaptureException>()),
      );
    });

    test('android channel result {bytes,width,height}', () {
      final parsed = ScreenCapture.parseChannelResult({
        'bytes': Uint8List.fromList([9, 9]),
        'width': 1080,
        'height': 2400,
      });
      expect(parsed.source, 'android');
      expect(parsed.width, 1080);
    });

    test('android channel result without bytes is a plain error', () {
      expect(
        () => ScreenCapture.parseChannelResult({'width': 1}),
        throwsA(isA<ScreenCaptureException>()),
      );
      expect(
        () => ScreenCapture.parseChannelResult({
          'bytes': Uint8List(0),
          'width': 1,
          'height': 1,
        }),
        throwsA(isA<ScreenCaptureException>()),
      );
    });
  });
}
