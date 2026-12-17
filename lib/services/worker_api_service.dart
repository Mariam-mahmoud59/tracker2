import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import '../core/config/backend_config.dart';

class WorkerApiException implements Exception {
  const WorkerApiException(this.code, this.message, {this.statusCode});

  final String code;
  final String message;
  final int? statusCode;

  @override
  String toString() => 'WorkerApiException($code): $message';
}

/// Minimal HTTP client for the Cloudflare Worker backend.
///
/// It sends the Firebase ID token (verified by the Worker) and never contains
/// API keys or service-account credentials.
class WorkerApiService {
  WorkerApiService({FirebaseAuth? auth, http.Client? client, String? baseUrl})
    : _auth = auth ?? FirebaseAuth.instance,
      _client = client ?? http.Client(),
      _baseUrl = (baseUrl ?? BackendConfig.workerBaseUrl).trim();

  final FirebaseAuth _auth;
  final http.Client _client;
  final String _baseUrl;

  bool get isConfigured => _baseUrl.isNotEmpty;

  Uri _uri(String path) {
    final base = _baseUrl.endsWith('/')
        ? _baseUrl.substring(0, _baseUrl.length - 1)
        : _baseUrl;
    return Uri.parse('$base$path');
  }

  Future<Map<String, dynamic>> postJson(
    String path,
    Map<String, dynamic> body, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (!isConfigured) {
      throw const WorkerApiException(
        'not-configured',
        'The server endpoint is not configured. Set WORKER_BASE_URL.',
      );
    }

    final user = _auth.currentUser;
    if (user == null) {
      throw const WorkerApiException(
        'unauthenticated',
        'Please sign in and try again.',
      );
    }

    final String idToken;
    try {
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) {
        throw const WorkerApiException(
          'unauthenticated',
          'Could not get your sign-in token. Please sign in again.',
        );
      }
      idToken = token;
    } on WorkerApiException {
      rethrow;
    } on FirebaseAuthException {
      throw const WorkerApiException(
        'unauthenticated',
        'Your sign-in session could not be verified. Please sign in again.',
      );
    } catch (_) {
      throw const WorkerApiException(
        'unauthenticated',
        'Could not get your sign-in token. Please sign in again.',
      );
    }

    try {
      final response = await _client
          .post(
            _uri(path),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $idToken',
            },
            body: jsonEncode(body),
          )
          .timeout(timeout);

      Map<String, dynamic>? decoded;
      if (response.body.isNotEmpty) {
        try {
          final raw = jsonDecode(response.body);
          if (raw is Map<String, dynamic>) {
            decoded = raw;
          } else {
            throw const WorkerApiException(
              'internal',
              'The server returned an unexpected response. Please try again.',
            );
          }
        } on WorkerApiException {
          rethrow;
        } catch (_) {
          throw const WorkerApiException(
            'internal',
            'The server returned an unexpected response. Please try again.',
          );
        }
      }

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return decoded ?? <String, dynamic>{};
      }

      final error = decoded?['error'];
      if (error is Map) {
        final code = (error['code'] as String?) ?? 'internal';
        final message =
            (error['message'] as String?) ?? 'The server request failed.';
        throw WorkerApiException(code, message, statusCode: response.statusCode);
      }

      throw WorkerApiException(
        'internal',
        'The server request failed (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    } on WorkerApiException {
      rethrow;
    } on TimeoutException {
      throw const WorkerApiException(
        'unavailable',
        'The server took too long to respond. Check your connection and try again.',
      );
    } on http.ClientException {
      throw const WorkerApiException(
        'unavailable',
        'Could not reach the server. Check your internet connection.',
      );
    } catch (error) {
      // e.g. SocketException on mobile/desktop without importing dart:io.
      final text = error.toString().toLowerCase();
      if (text.contains('socket') || text.contains('network') || text.contains('failed host lookup')) {
        throw const WorkerApiException(
          'unavailable',
          'Could not reach the server. Check your internet connection.',
        );
      }
      rethrow;
    }
  }
}
