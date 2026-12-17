import '../models/quiz_model.dart';
import '../services/quiz_ai_service.dart';

/// Validates everything that comes back from the Cloud Function before the
/// teacher sees it. The server validates too; this layer protects the UI from
/// malformed payloads (for example after an unexpected backend change).
class QuizAiRepository {
  QuizAiRepository({QuizAiService? service})
    : _service = service ?? QuizAiService();

  final QuizAiService _service;

  Future<List<QuizQuestionDraft>> generateQuestions({
    required String topic,
    int count = 5,
    List<String> excludeQuestions = const [],
  }) async {
    final cleanTopic = topic.trim();
    if (cleanTopic.length < 3) {
      throw const QuizAiException(
        QuizAiFailure.invalidRequest,
        'Describe the quiz topic in a few words first.',
      );
    }

    final rawQuestions = await _service.generateQuestions(
      topic: cleanTopic,
      count: count,
      excludeQuestions: excludeQuestions,
    );
    return _parseQuestions(rawQuestions, count);
  }

  List<QuizQuestionDraft> _parseQuestions(
    List<dynamic> rawQuestions,
    int expectedCount,
  ) {
    if (rawQuestions.length != expectedCount) {
      throw const QuizAiException(
        QuizAiFailure.invalidResponse,
        'The AI service did not return the expected number of questions. Please try again.',
      );
    }

    final drafts = <QuizQuestionDraft>[];
    final seenQuestions = <String>{};

    for (final rawQuestion in rawQuestions) {
      if (rawQuestion is! Map) {
        throw _invalidResponse();
      }

      late final Map<String, dynamic> questionMap;
      try {
        questionMap = Map<String, dynamic>.from(rawQuestion);
      } catch (_) {
        throw _invalidResponse();
      }

      final question = questionMap['question'];
      final options = questionMap['options'];
      final correctIndex = questionMap['correctIndex'];

      if (question is! String || options is! List || options.length != 4) {
        throw _invalidResponse();
      }
      if (correctIndex is! num ||
          correctIndex != correctIndex.roundToDouble() ||
          correctIndex < 0 ||
          correctIndex > 3) {
        throw _invalidResponse();
      }

      final cleanQuestion = question.trim();
      if (cleanQuestion.isEmpty || seenQuestions.contains(cleanQuestion)) {
        throw _invalidResponse();
      }
      seenQuestions.add(cleanQuestion);

      final cleanOptions = <String>[];
      for (final option in options) {
        if (option is! String) throw _invalidResponse();
        final cleanOption = option.trim();
        if (cleanOption.isEmpty) throw _invalidResponse();
        cleanOptions.add(cleanOption);
      }
      if (cleanOptions.toSet().length != 4) throw _invalidResponse();

      final draft = QuizQuestionDraft(
        question: cleanQuestion,
        options: cleanOptions,
        correctAnswerIndex: correctIndex.toInt(),
      );
      if (!draft.isValid) throw _invalidResponse();
      drafts.add(draft);
    }

    return drafts;
  }

  QuizAiException _invalidResponse() => const QuizAiException(
    QuizAiFailure.invalidResponse,
    'The AI service returned invalid questions. Please try again.',
  );
}
