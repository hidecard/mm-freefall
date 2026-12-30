import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/provider_planner.dart';
import 'package:mm_freefall/models/action.dart';
import 'package:mm_freefall/models/screen_frame.dart';

void main() {
  final frame = ScreenFrame(
    pngBytes: Uint8List.fromList([137, 80, 78, 71, 1, 2]),
    width: 800,
    height: 600,
    source: 'brain',
  );

  group('ProviderPlanner.buildRequestBody', () {
    test('text-only body matches the v0.1.0 shape', () {
      final body = ProviderPlanner.buildRequestBody(
        model: 'gpt-4o-mini',
        request: 'scroll down',
      );
      final messages = body['messages'] as List;
      expect(body['model'], 'gpt-4o-mini');
      expect((messages[0] as Map)['content'], ProviderPlanner.systemPrompt);
      expect((messages[1] as Map)['content'], 'scroll down');
    });

    test('vision body has text + image_url data URI parts', () {
      final body = ProviderPlanner.buildRequestBody(
        model: 'gpt-4o-mini',
        request: 'click the blue button',
        screen: frame,
      );
      final messages = body['messages'] as List;
      expect((messages[0] as Map)['content'], contains('screenshot'));
      final parts = (messages[1] as Map)['content'] as List;
      expect(parts, hasLength(2));
      expect((parts[0] as Map)['type'], 'text');
      expect((parts[0] as Map)['text'], 'click the blue button');
      expect((parts[1] as Map)['type'], 'image_url');
      final url = ((parts[1] as Map)['image_url'] as Map)['url'] as String;
      expect(url, startsWith('data:image/png;base64,'));
      expect(base64Decode(url.split(',').last), frame.pngBytes);
    });

    test('body is JSON-encodable and never contains an API key', () {
      final encoded = jsonEncode(
        ProviderPlanner.buildRequestBody(
          model: 'm',
          request: 'hi',
          screen: frame,
        ),
      );
      expect(encoded, isNot(contains('Bearer')));
      expect(encoded, contains('image_url'));
    });
  });

  test('Demo planner ignores any screen frame (never sends)', () async {
    final plan = await const ProviderPlanner().plan(
      'scroll down',
      const ProviderSettings(),
      screen: frame,
    );
    expect(plan, isNotEmpty);
    expect(plan.first.label, contains('Demo plan'));
  });
}
