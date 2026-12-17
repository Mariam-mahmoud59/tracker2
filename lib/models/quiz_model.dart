class QuizQuestionDraft {
  final String question;
  final List<String> options;
  final int correctAnswerIndex;

  const QuizQuestionDraft({
    required this.question,
    required this.options,
    required this.correctAnswerIndex,
  });

  bool get isValid =>
      question.trim().isNotEmpty &&
      options.length == 4 &&
      options.every((option) => option.trim().isNotEmpty) &&
      correctAnswerIndex >= 0 &&
      correctAnswerIndex < 4;

  Map<String, dynamic> toPublicMap() => {
        'question': question.trim(),
        'options': options.map((option) => option.trim()).toList(),
      };
}

class QuizQuestionModel {
  final String question;
  final List<String> options;

  const QuizQuestionModel({required this.question, required this.options});

  factory QuizQuestionModel.fromMap(Map<String, dynamic> map) {
    final rawOptions = map['options'];
    if (map['question'] is! String ||
        rawOptions is! List ||
        rawOptions.length != 4 ||
        rawOptions.any((option) => option is! String)) {
      throw const FormatException('Invalid quiz question data.');
    }
    return QuizQuestionModel(
      question: map['question'] as String,
      options: rawOptions.cast<String>(),
    );
  }
}

class QuizAttemptData {
  final String sessionID;
  final DateTime expiryTime;
  final List<QuizQuestionModel> questions;
  final List<int> previousAnswers;
  final int? score;
  final bool submitted;
  final bool gradingFailed;

  const QuizAttemptData({
    required this.sessionID,
    required this.expiryTime,
    required this.questions,
    this.previousAnswers = const [],
    this.score,
    this.submitted = false,
    this.gradingFailed = false,
  });
}

class QuizSubmissionModel {
  final List<int> answers;
  final int? score;
  final bool gradingFailed;

  const QuizSubmissionModel({
    required this.answers,
    this.score,
    this.gradingFailed = false,
  });

  factory QuizSubmissionModel.fromMap(Map<String, dynamic> map) {
    final rawAnswers = map['answers'];
    return QuizSubmissionModel(
      answers: rawAnswers is List
          ? rawAnswers.whereType<num>().map((answer) => answer.toInt()).toList()
          : const [],
      score: (map['gradedScore'] as num?)?.toInt(),
      gradingFailed: map['gradingStatus'] == 'failed',
    );
  }
}
