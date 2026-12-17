import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/quiz_model.dart';
import '../../viewmodels/attendance_viewmodel.dart';
import '../../widgets/animated_success_check.dart';

class QuizAttemptDialog extends StatelessWidget {
  const QuizAttemptDialog({super.key});

  String _formatRemaining(Duration remaining) {
    final minutes = remaining.inMinutes;
    final seconds = remaining.inSeconds
        .remainder(60)
        .toString()
        .padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<AttendanceViewModel>(
      builder: (context, viewModel, _) {
        final attempt = viewModel.quizAttempt;
        final bodyKey = viewModel.isLoadingQuiz
            ? 'loading'
            : attempt == null
            ? 'missing'
            : attempt.submitted
            ? 'submitted'
            : 'questions';

        return AlertDialog(
          title: const Text('Quiz Attendance'),
          content: SizedBox(
            width: double.maxFinite,
            height: MediaQuery.sizeOf(context).height * 0.68,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) {
                final scale = Tween<double>(begin: 0.98, end: 1).animate(
                  CurvedAnimation(parent: animation, curve: Curves.easeOut),
                );
                return FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(scale: scale, child: child),
                );
              },
              child: KeyedSubtree(
                key: ValueKey(bodyKey),
                child: _buildBody(context, viewModel, attempt),
              ),
            ),
          ),
          actions: [
            if (attempt != null && !attempt.submitted)
              FilledButton(
                onPressed:
                    viewModel.isSubmittingQuiz ||
                        viewModel.isQuizExpired ||
                        viewModel.quizAnswers.length != 5
                    ? null
                    : viewModel.submitQuiz,
                child: viewModel.isSubmittingQuiz
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Submit Quiz'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  Widget _buildBody(
    BuildContext context,
    AttendanceViewModel viewModel,
    QuizAttemptData? attempt,
  ) {
    if (viewModel.isLoadingQuiz) {
      return const SizedBox(
        height: 90,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (attempt == null) {
      return Text(viewModel.quizMessage ?? 'Could not load the quiz.');
    }
    if (attempt.submitted) {
      return _buildSubmittedContent(context, viewModel);
    }
    return _buildQuestionContent(context, viewModel);
  }

  Widget _buildSubmittedContent(
    BuildContext context,
    AttendanceViewModel viewModel,
  ) {
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AnimatedSuccessCheck(size: 48),
          const SizedBox(height: 12),
          Text(
            viewModel.quizMessage ?? 'Quiz submitted.',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
            child: viewModel.isQuizGrading
                ? const Padding(
                    padding: EdgeInsets.only(top: 16),
                    child: LinearProgressIndicator(),
                  )
                : const SizedBox.shrink(),
          ),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 300),
            switchInCurve: Curves.easeOutBack,
            child: viewModel.quizScore == null
                ? const SizedBox.shrink(key: ValueKey('no-score'))
                : Padding(
                    key: const ValueKey('score'),
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      'Score: ${viewModel.quizScore}/5',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 20,
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuestionContent(
    BuildContext context,
    AttendanceViewModel viewModel,
  ) {
    final attempt = viewModel.quizAttempt!;
    final expired = viewModel.isQuizExpired;
    final theme = Theme.of(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: expired
                ? theme.colorScheme.errorContainer
                : theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Icon(
                Icons.timer_outlined,
                color: expired ? theme.colorScheme.onErrorContainer : null,
              ),
              const SizedBox(width: 8),
              Text(
                _formatRemaining(viewModel.quizRemaining),
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: expired ? theme.colorScheme.onErrorContainer : null,
                ),
              ),
              const Spacer(),
              Text('${viewModel.quizAnswers.length}/5 answered'),
            ],
          ),
        ),
        const SizedBox(height: 8),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          child: viewModel.quizMessage == null
              ? const SizedBox.shrink(key: ValueKey('no-quiz-message'))
              : Padding(
                  key: ValueKey(viewModel.quizMessage),
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    viewModel.quizMessage!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
        ),
        Expanded(
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: attempt.questions.length,
            itemBuilder: (context, questionIndex) {
              final question = attempt.questions[questionIndex];
              final answered = viewModel.quizAnswers.containsKey(questionIndex);
              return AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOut,
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: answered
                      ? theme.colorScheme.primaryContainer.withValues(
                          alpha: 0.28,
                        )
                      : theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: answered
                        ? theme.colorScheme.primary.withValues(alpha: 0.4)
                        : theme.colorScheme.outlineVariant,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${questionIndex + 1}. ${question.question}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      for (
                        var optionIndex = 0;
                        optionIndex < question.options.length;
                        optionIndex++
                      )
                        RadioListTile<int>(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text(question.options[optionIndex]),
                          value: optionIndex,
                          groupValue: viewModel.quizAnswers[questionIndex],
                          onChanged: expired
                              ? null
                              : (value) {
                                  if (value != null) {
                                    viewModel.selectQuizAnswer(
                                      questionIndex,
                                      value,
                                    );
                                  }
                                },
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
