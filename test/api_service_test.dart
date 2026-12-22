import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:athletiq/services/api_service.dart';

void main() {
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  test(
    'Android defaults to physical-device backend unless emulator is selected',
    () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      const isEmulator = bool.fromEnvironment('ANDROID_EMULATOR');

      expect(
        ApiService().baseUrl,
        isEmulator ? 'http://10.0.2.2:8000' : 'http://192.168.1.17:8000',
      );
    },
  );

  test('explicit physical Android URL is configurable', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    expect(
      ApiService(baseUrl: 'http://192.168.1.44:8000/').baseUrl,
      'http://192.168.1.44:8000',
    );
  });

  test('health endpoint returns the backend response', () async {
    final service = ApiService(
      baseUrl: 'http://192.168.1.33:8000',
      client: MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/health');
        return http.Response('{"status":"healthy"}', 200);
      }),
    );

    expect(await service.getJson('/health'), {'status': 'healthy'});
  });

  test(
    'malformed successful response is not accepted as a health result',
    () async {
      final service = ApiService(
        client: MockClient((_) async => http.Response('[]', 200)),
      );

      await expectLater(
        service.getJson('/health'),
        throwsA(
          isA<ApiException>().having(
            (error) => error.kind,
            'kind',
            ApiFailureKind.invalidResponse,
          ),
        ),
      );
    },
  );

  test('connection-refused errors are distinguished from timeouts', () async {
    final service = ApiService(
      baseUrl: 'http://192.168.1.33:8000',
      client: MockClient(
        (_) async => throw http.ClientException(
          'Connection refused',
          Uri.parse('http://192.168.1.33:8000/health'),
        ),
      ),
    );

    await expectLater(
      service.getJson('/health'),
      throwsA(
        isA<ApiException>().having(
          (error) => error.kind,
          'kind',
          ApiFailureKind.connectionRefused,
        ),
      ),
    );
  });

  test('socket timeout errors remain classified as timeouts', () async {
    final service = ApiService(
      client: MockClient((_) async => throw http.ClientException('Timed out')),
    );

    await expectLater(
      service.getJson('/health'),
      throwsA(
        isA<ApiException>().having(
          (error) => error.kind,
          'kind',
          ApiFailureKind.timeout,
        ),
      ),
    );
  });

  test('host-resolution errors are identified', () async {
    final service = ApiService(
      client: MockClient(
        (_) async => throw http.ClientException('Failed host lookup'),
      ),
    );

    await expectLater(
      service.getJson('/health'),
      throwsA(
        isA<ApiException>()
            .having(
              (error) => error.kind,
              'kind',
              ApiFailureKind.hostResolution,
            )
            .having(
              (error) => error.message,
              'message',
              contains('resolve the backend host'),
            ),
      ),
    );
  });

  test('request timeout identifies configured host and LAN checks', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final service = ApiService(
      baseUrl: 'http://192.168.1.33:8000',
      timeout: const Duration(milliseconds: 5),
      client: MockClient((_) => Completer<http.Response>().future),
    );

    await expectLater(
      service.getJson('/health'),
      throwsA(
        isA<ApiException>()
            .having(
              (error) => error.message,
              'message',
              contains('192.168.1.33:8000'),
            )
            .having((error) => error.message, 'message', contains('same Wi-Fi'))
            .having((error) => error.kind, 'kind', ApiFailureKind.timeout),
      ),
    );
  });
}
