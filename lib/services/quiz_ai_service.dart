import 'worker_api_service.dart';

enum QuizAiFailure {
  unauthenticated,
  permissionDenied,
  invalidRequest,
  rateLimited,
  unavailable,
  timeout,
  server,
  invalidResponse,
  notConfigured,
}

class QuizAiException implements Exception {
  const QuizAiException(this.failure, this.message, {this.cause});

  final QuizAiFailure failure;
  final String message;
  final Object? cause;

  @override
  String toString() => 'QuizAiException($failure): $message';
}

/// Calls the Cloudflare Worker AI endpoint.
///
/// The Gemini API key is stored only in Worker secrets. The app sends the
/// Firebase ID token so the Worker can verify the teacher role server-side.
class QuizAiService {
  QuizAiService({WorkerApiService? api}) : _api = api ?? WorkerApiService();

  static const String path = '/api/quiz/generate';

  final WorkerApiService _api;

  Future<List<dynamic>> generateQuestions({
    required String topic,
    int count = 5,
    List<String> excludeQuestions = const [],
  }) async {
    try {
      final data = await _api.postJson(path, {
        'topic': topic,
        'count': count,
        if (excludeQuestions.isNotEmpty) 'excludeQuestions': excludeQuestions,
      }, timeout: const Duration(seconds: 60));
      final questions = data['questions'];
      if (questions is! List) {
        throw const QuizAiException(
          QuizAiFailure.invalidResponse,
          'The AI service returned an unexpected response. Please try again.',
        );
      }
      return questions;
    } on QuizAiException {
      rethrow;
    } on WorkerApiException catch (error) {
      throw _mapError(error);
    } catch (error) {
      throw QuizAiException(
        QuizAiFailure.server,
        'Could not generate questions. Please try again.',
        cause: error,
      );
    }
  }

  QuizAiException _mapError(WorkerApiException error) {
    final message = error.message.trim().isNotEmpty
        ? error.message.trim()
        : 'Could not generate questions. Please try again.';
    switch (error.code) {
      case 'unauthenticated':
        return QuizAiException(QuizAiFailure.unauthenticated, message);
      case 'permission-denied':
        return QuizAiException(QuizAiFailure.permissionDenied, message);
      case 'invalid-argument':
        return QuizAiException(QuizAiFailure.invalidRequest, message);
      case 'resource-exhausted':
        return QuizAiException(QuizAiFailure.rateLimited, message);
      case 'deadline-exceeded':
        return QuizAiException(QuizAiFailure.timeout, message);
      case 'unavailable':
        return QuizAiException(QuizAiFailure.unavailable, message);
      case 'not-configured':
        return QuizAiException(QuizAiFailure.notConfigured, message);
      default:
        return QuizAiException(QuizAiFailure.server, message, cause: error);
    }
  }
}
