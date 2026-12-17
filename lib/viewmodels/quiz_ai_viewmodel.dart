import 'package:flutter/foundation.dart';

import '../models/quiz_model.dart';
import '../repositories/quiz_ai_repository.dart';
import '../services/quiz_ai_service.dart';

class QuizAiViewModel extends ChangeNotifier {
  QuizAiViewModel(this._repository);

  final QuizAiRepository _repository;

  bool _isGenerating = false;
  String? _errorMessage;

  bool get isGenerating => _isGenerating;
  String? get errorMessage => _errorMessage;

  void clearError() {
    if (_errorMessage == null) return;
    _errorMessage = null;
    notifyListeners();
  }

  /// Returns the generated drafts, or `null` when generation failed. The
  /// returned questions are never published automatically: the teacher must
  /// edit and approve them in the quiz setup dialog first.
  Future<List<QuizQuestionDraft>?> generateQuestions({
    required String topic,
    int count = 5,
    List<String> excludeQuestions = const [],
  }) async {
    if (_isGenerating) return null;

    _isGenerating = true;
    _errorMessage = null;
    notifyListeners();

    try {
      return await _repository.generateQuestions(
        topic: topic,
        count: count,
        excludeQuestions: excludeQuestions,
      );
    } on QuizAiException catch (error) {
      _errorMessage = error.message;
      return null;
    } catch (_) {
      _errorMessage = 'Could not generate questions. Please try again.';
      return null;
    } finally {
      _isGenerating = false;
      notifyListeners();
    }
  }
}
