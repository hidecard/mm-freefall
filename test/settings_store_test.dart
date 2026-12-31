import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/app_notes.dart';
import 'package:mm_freefall/engine/settings_store.dart';
import 'package:mm_freefall/models/action.dart';

void main() {
  group('SecureSettingsStore encode/decode', () {
    test('round-trips provider, key and screen toggles', () {
      const saved = PersistedSettings(
        provider: ProviderSettings(
          kind: ProviderKind.openAiCompatible,
          baseUrl: 'https://example.test/v1',
          model: 'some-model',
          apiKey: 'sk-test-not-real',
        ),
        sendScreenToModel: true,
        screenConsentGiven: true,
      );
      final decoded = SecureSettingsStore.decode(
        SecureSettingsStore.encode(saved),
      );
      expect(decoded, isNotNull);
      expect(decoded!.provider.kind, ProviderKind.openAiCompatible);
      expect(decoded.provider.baseUrl, 'https://example.test/v1');
      expect(decoded.provider.model, 'some-model');
      expect(decoded.provider.apiKey, 'sk-test-not-real');
      expect(decoded.sendScreenToModel, isTrue);
      expect(decoded.screenConsentGiven, isTrue);
    });

    test('defaults: send-screen OFF, consent not given', () {
      final decoded = SecureSettingsStore.decode(
        SecureSettingsStore.encode(
          const PersistedSettings(provider: ProviderSettings()),
        ),
      );
      expect(decoded!.sendScreenToModel, isFalse);
      expect(decoded.screenConsentGiven, isFalse);
      expect(decoded.provider.kind, ProviderKind.demo);
    });

    test('round-trips per-app notes and ask-model toggle', () {
      const saved = PersistedSettings(
        provider: ProviderSettings(kind: ProviderKind.ollama),
        appNotes: [AppNote(app: 'Chrome', note: 'Top search box.')],
        askModelToDecide: true,
      );
      final decoded = SecureSettingsStore.decode(
        SecureSettingsStore.encode(saved),
      );
      expect(decoded!.appNotes, saved.appNotes);
      expect(decoded.askModelToDecide, isTrue);
      // Old saves without the new keys default safely.
      final old = SecureSettingsStore.decode({'provider_kind': 'demo'});
      expect(old!.appNotes, isEmpty);
      expect(old.askModelToDecide, isFalse);
    });

    test('speak-results defaults OFF and round-trips', () {
      final defaults = SecureSettingsStore.decode(
        SecureSettingsStore.encode(
          const PersistedSettings(provider: ProviderSettings()),
        ),
      );
      expect(defaults!.speakResults, isFalse);
      // Old saves without the key default OFF too.
      final old = SecureSettingsStore.decode({'provider_kind': 'demo'});
      expect(old!.speakResults, isFalse);
      final on = SecureSettingsStore.decode(
        SecureSettingsStore.encode(
          const PersistedSettings(
            provider: ProviderSettings(),
            speakResults: true,
          ),
        ),
      );
      expect(on!.speakResults, isTrue);
    });

    test('nothing saved decodes to null', () {
      expect(SecureSettingsStore.decode({'provider_kind': null}), isNull);
      expect(SecureSettingsStore.decode({}), isNull);
    });

    test('unknown provider kind falls back to Demo, no crash', () {
      final decoded = SecureSettingsStore.decode({
        'provider_kind': 'from-the-future',
        'provider_api_key': 'k',
      });
      expect(decoded!.provider.kind, ProviderKind.demo);
      expect(decoded.provider.apiKey, 'k');
      expect(decoded.sendScreenToModel, isFalse);
    });
  });

  group('MemorySettingsStore (fallback / fake)', () {
    test('save, load, clear key keeps the rest', () async {
      final store = MemorySettingsStore();
      expect(await store.load(), isNull);
      await store.save(
        const PersistedSettings(
          provider: ProviderSettings(
            kind: ProviderKind.ollama,
            baseUrl: 'http://127.0.0.1:11434/v1',
            model: 'llama3.1',
            apiKey: 'secret',
          ),
          sendScreenToModel: true,
          appNotes: [AppNote(app: 'Chrome', note: 'n')],
          askModelToDecide: true,
        ),
      );
      var loaded = await store.load();
      expect(loaded!.provider.apiKey, 'secret');
      await store.clearSavedKey();
      loaded = await store.load();
      expect(loaded!.provider.apiKey, isEmpty);
      expect(loaded.provider.kind, ProviderKind.ollama);
      expect(loaded.provider.model, 'llama3.1');
      expect(loaded.sendScreenToModel, isTrue);
      expect(loaded.appNotes.single.app, 'Chrome');
      expect(loaded.askModelToDecide, isTrue);
    });

    test('clearing with nothing saved is a no-op', () async {
      final store = MemorySettingsStore();
      await store.clearSavedKey();
      expect(await store.load(), isNull);
    });
  });
}
