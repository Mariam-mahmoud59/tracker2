import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/quiz_model.dart';
import '../../viewmodels/quiz_ai_viewmodel.dart';
import '../../widgets/animated_success_check.dart';

class QuizSetupResult {
  const QuizSetupResult({required this.questions, required this.topic});

  final List<QuizQuestionDraft> questions;
  final String topic;
}

class QuizSetupDialog extends StatefulWidget {
  const QuizSetupDialog({
    super.key,
    this.initialQuestions = const [],
    this.initialTopic = '',
    this.allowAiGeneration = false,
  });

  final List<QuizQuestionDraft> initialQuestions;
  final String initialTopic;

  /// The caller passes whether the signed-in user is a teacher. The Cloud
  /// Function enforces this again on the server.
  final bool allowAiGeneration;

  @override
  State<QuizSetupDialog> createState() => _QuizSetupDialogState();
}

class _QuizSetupDialogState extends State<QuizSetupDialog> {
  static const int _questionCount = 5;
  static const int _optionCount = 4;

  late final List<TextEditingController> _questionControllers;
  late final List<List<TextEditingController>> _optionControllers;
  final List<int?> _correctAnswers = List<int?>.filled(_questionCount, null);
  final Set<int> _aiQuestionIndexes = {};
  late final TextEditingController _topicController;

  bool _reviewing = false;
  bool _aiPanelOpen = false;
  bool _generatingAll = false;
  int? _regeneratingIndex;
  String _lastAiTopic = '';
  String? _errorMessage;
  String? _aiNotice;

  bool get _aiBusy => _generatingAll || _regeneratingIndex != null;

  String get _effectiveTopic {
    final typed = _topicController.text.trim();
    if (typed.isNotEmpty) return typed;
    return _lastAiTopic.trim();
  }

  @override
  void initState() {
    super.initState();
    _topicController = TextEditingController(text: widget.initialTopic.trim());
    _lastAiTopic = widget.initialTopic.trim();
    _questionControllers = List.generate(
      _questionCount,
      (index) => TextEditingController(
        text: index < widget.initialQuestions.length
            ? widget.initialQuestions[index].question
            : '',
      ),
    );
    _optionControllers = List.generate(
      _questionCount,
      (questionIndex) => List.generate(
        _optionCount,
        (optionIndex) => TextEditingController(
          text:
              questionIndex < widget.initialQuestions.length &&
                  optionIndex <
                      widget.initialQuestions[questionIndex].options.length
              ? widget.initialQuestions[questionIndex].options[optionIndex]
              : '',
        ),
      ),
    );
    for (
      var index = 0;
      index < widget.initialQuestions.length && index < _questionCount;
      index++
    ) {
      _correctAnswers[index] =
          widget.initialQuestions[index].correctAnswerIndex;
    }
  }

  @override
  void dispose() {
    for (final controller in _questionControllers) {
      controller.dispose();
    }
    for (final options in _optionControllers) {
      for (final controller in options) {
        controller.dispose();
      }
    }
    _topicController.dispose();
    super.dispose();
  }

  List<QuizQuestionDraft> _buildDrafts() => List.generate(
    _questionCount,
    (questionIndex) => QuizQuestionDraft(
      question: _questionControllers[questionIndex].text.trim(),
      options: _optionControllers[questionIndex]
          .map((controller) => controller.text.trim())
          .toList(),
      correctAnswerIndex: _correctAnswers[questionIndex] ?? -1,
    ),
  );

  void _reviewQuestions() {
    final drafts = _buildDrafts();
    if (drafts.any((draft) => !draft.isValid)) {
      setState(() {
        _reviewing = false;
        _errorMessage =
            'Complete every question, all four options, and choose one correct answer.';
      });
      return;
    }
    setState(() {
      _errorMessage = null;
      _aiPanelOpen = false;
      _reviewing = true;
    });
  }

  void _fillQuestion(int index, QuizQuestionDraft draft) {
    _questionControllers[index].text = draft.question;
    for (var optionIndex = 0; optionIndex < _optionCount; optionIndex++) {
      _optionControllers[index][optionIndex].text =
          optionIndex < draft.options.length ? draft.options[optionIndex] : '';
    }
    _correctAnswers[index] = draft.correctAnswerIndex;
  }

  void _applyGeneratedQuestions(
    List<QuizQuestionDraft> questions, {
    int? onlyIndex,
  }) {
    if (questions.isEmpty) return;
    if (onlyIndex != null) {
      _fillQuestion(onlyIndex, questions.first);
      _aiQuestionIndexes.add(onlyIndex);
      return;
    }

    final count = questions.length < _questionCount
        ? questions.length
        : _questionCount;
    for (var index = 0; index < count; index++) {
      _fillQuestion(index, questions[index]);
    }
    for (var index = count; index < _questionCount; index++) {
      _clearQuestionFields(index);
    }
    _aiQuestionIndexes
      ..clear()
      ..addAll(List.generate(count, (index) => index));
  }

  void _clearQuestionFields(int index) {
    _questionControllers[index].clear();
    for (final controller in _optionControllers[index]) {
      controller.clear();
    }
    _correctAnswers[index] = null;
    _aiQuestionIndexes.remove(index);
  }

  void _deleteQuestion(int index, {bool leaveReview = false}) {
    setState(() {
      _clearQuestionFields(index);
      _errorMessage = null;
      _aiNotice = null;
      if (leaveReview) _reviewing = false;
    });
  }

  Future<bool> _confirmReplaceExisting() async {
    final hasContent = _buildDrafts().any(
      (draft) =>
          draft.question.isNotEmpty ||
          draft.options.any((option) => option.isNotEmpty),
    );
    if (!hasContent) return true;

    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Replace current questions?'),
        content: const Text(
          'Generating five new questions will replace what is currently in the '
          'form. You can still edit or regenerate each question afterwards.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Generate and replace'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> _generateAll() async {
    final topic = _effectiveTopic;
    if (topic.length < 3) {
      setState(() {
        _errorMessage = 'Describe the quiz topic in a few words first.';
        _aiNotice = null;
      });
      return;
    }

    final viewModel = context.read<QuizAiViewModel>();
    setState(() {
      _generatingAll = true;
      _errorMessage = null;
      _aiNotice = null;
      _lastAiTopic = topic;
    });

    final questions = await viewModel.generateQuestions(
      topic: topic,
      count: _questionCount,
    );
    if (!mounted) return;

    setState(() {
      _generatingAll = false;
      if (questions == null) {
        _errorMessage =
            viewModel.errorMessage ?? 'Could not generate questions.';
        return;
      }
      _lastAiTopic = topic;
      if (_topicController.text.trim().isEmpty) {
        _topicController.text = topic;
      }
      _applyGeneratedQuestions(questions);
      _reviewing = false;
      _aiNotice =
          'AI generated 5 questions. Review and edit every question before approving them.';
    });
  }

  Future<void> _generateAllWithConfirmation() async {
    final confirmed = await _confirmReplaceExisting();
    if (!confirmed || !mounted) return;
    await _generateAll();
  }

  Future<void> _regenerateQuestion(int index) async {
    final topic = _effectiveTopic;
    if (topic.length < 3) {
      setState(() {
        _errorMessage =
            'Describe the quiz topic first, then regenerate this question.';
        _aiNotice = null;
      });
      return;
    }

    final existingQuestions = _buildDrafts()
        .asMap()
        .entries
        .where(
          (entry) =>
              entry.key != index && entry.value.question.trim().isNotEmpty,
        )
        .map((entry) => entry.value.question)
        .toList();

    final viewModel = context.read<QuizAiViewModel>();
    setState(() {
      _regeneratingIndex = index;
      _errorMessage = null;
      _aiNotice = null;
      _lastAiTopic = topic;
    });

    final questions = await viewModel.generateQuestions(
      topic: topic,
      count: 1,
      excludeQuestions: existingQuestions,
    );
    if (!mounted) return;

    setState(() {
      _regeneratingIndex = null;
      if (questions == null || questions.isEmpty) {
        _errorMessage =
            viewModel.errorMessage ?? 'Could not regenerate this question.';
        return;
      }
      _lastAiTopic = topic;
      if (_topicController.text.trim().isEmpty) {
        _topicController.text = topic;
      }
      _applyGeneratedQuestions(questions.take(1).toList(), onlyIndex: index);
      _reviewing = false;
      _aiNotice =
          'Question ${index + 1} was regenerated. Review it before approving.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final drafts = _buildDrafts();
    final readyCount = drafts.where((draft) => draft.isValid).length;
    final height = MediaQuery.sizeOf(context).height * 0.72;

    return PopScope(
      canPop: !_aiBusy,
      child: AlertDialog(
        titlePadding: const EdgeInsets.fromLTRB(20, 20, 12, 8),
        contentPadding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
        title: Row(
          children: [
            Icon(_reviewing ? Icons.fact_check_outlined : Icons.quiz_outlined),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _reviewing ? 'Review & approve questions' : 'Quiz questions',
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: double.maxFinite,
          height: height,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!_reviewing && widget.allowAiGeneration)
                _buildAiSection(context),
              if (!_reviewing) _buildReadyBanner(context, readyCount),
              _buildErrorBanner(context),
              _buildAiNotice(context),
              const SizedBox(height: 8),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 280),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) {
                    final offset = Tween<Offset>(
                      begin: const Offset(0.04, 0),
                      end: Offset.zero,
                    ).animate(animation);
                    return FadeTransition(
                      opacity: animation,
                      child: SlideTransition(position: offset, child: child),
                    );
                  },
                  child: _reviewing
                      ? _buildReviewList(context, drafts)
                      : _buildEditList(context),
                ),
              ),
            ],
          ),
        ),
        actions: [
          if (!_reviewing)
            TextButton(
              onPressed: _aiBusy ? null : () => Navigator.pop(context),
              child: const Text('Cancel'),
            )
          else
            TextButton(
              onPressed: _aiBusy
                  ? null
                  : () => setState(() => _reviewing = false),
              child: const Text('Back to edit'),
            ),
          FilledButton(
            onPressed: _reviewing
                ? (drafts.every((draft) => draft.isValid)
                      ? () => Navigator.pop(
                          context,
                          QuizSetupResult(
                            questions: drafts,
                            topic: _effectiveTopic,
                          ),
                        )
                      : null)
                : (_aiBusy ? null : _reviewQuestions),
            child: Text(
              _reviewing ? 'Approve & Use Questions' : 'Review Questions',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAiSection(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        children: [
          ListTile(
            contentPadding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
            leading: const Icon(Icons.auto_awesome),
            title: const Text('Generate questions with AI'),
            subtitle: const Text(
              'Describe the topic and the secure backend writes five MCQs.',
            ),
            trailing: IconButton(
              tooltip: _aiPanelOpen ? 'Hide AI generator' : 'Open AI generator',
              onPressed: _aiBusy
                  ? null
                  : () => setState(() => _aiPanelOpen = !_aiPanelOpen),
              icon: AnimatedRotation(
                turns: _aiPanelOpen ? 0.5 : 0,
                duration: const Duration(milliseconds: 220),
                child: const Icon(Icons.expand_more),
              ),
            ),
            onTap: _aiBusy
                ? null
                : () => setState(() => _aiPanelOpen = !_aiPanelOpen),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
            child: _aiPanelOpen
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: _topicController,
                          enabled: !_aiBusy,
                          minLines: 1,
                          maxLines: 2,
                          maxLength: 400,
                          textInputAction: TextInputAction.newline,
                          decoration: const InputDecoration(
                            labelText: 'Quiz topic or description',
                            hintText:
                                'e.g. Photosynthesis for first-year biology',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 6),
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          child: _generatingAll
                              ? Row(
                                  key: const ValueKey('ai-generating'),
                                  children: [
                                    const SizedBox.square(
                                      dimension: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    const Expanded(
                                      child: Text('Generating five questions…'),
                                    ),
                                  ],
                                )
                              : Text(
                                  key: const ValueKey('ai-idle'),
                                  'Nothing is saved or started until you '
                                  'review and approve the questions.',
                                  style: theme.textTheme.bodySmall,
                                ),
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: _aiBusy
                                ? null
                                : _generateAllWithConfirmation,
                            icon: const Icon(Icons.auto_awesome),
                            label: const Text('Generate 5 questions'),
                          ),
                        ),
                      ],
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _buildReadyBanner(BuildContext context, int readyCount) {
    final theme = Theme.of(context);
    final complete = readyCount == _questionCount;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: complete
            ? Colors.green.withValues(alpha: 0.12)
            : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(
            complete ? Icons.check_circle_outline : Icons.edit_note,
            size: 18,
            color: complete ? Colors.green.shade700 : null,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              complete
                  ? 'All 5 questions are ready. Review them before approving.'
                  : '$readyCount of $_questionCount questions ready. Complete '
                        'all of them to review.',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
      child: _errorMessage == null
          ? const SizedBox.shrink()
          : Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
              decoration: BoxDecoration(
                color: theme.colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.error_outline,
                    size: 18,
                    color: theme.colorScheme.onErrorContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _errorMessage!,
                      style: TextStyle(
                        color: theme.colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Dismiss',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => setState(() => _errorMessage = null),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildAiNotice(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      child: _aiNotice == null
          ? const SizedBox.shrink()
          : Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const AnimatedSuccessCheck(size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _aiNotice!,
                      style: TextStyle(
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildEditList(BuildContext context) {
    final theme = Theme.of(context);
    return ListView.builder(
      key: const ValueKey('quiz-edit-list'),
      itemCount: _questionCount,
      itemBuilder: (context, questionIndex) {
        final isAiQuestion = _aiQuestionIndexes.contains(questionIndex);
        final isRegenerating = _regeneratingIndex == questionIndex;
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'Question ${questionIndex + 1}',
                      style: theme.textTheme.titleSmall,
                    ),
                    if (isAiQuestion) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.auto_awesome,
                              size: 12,
                              color: theme.colorScheme.onPrimaryContainer,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              'AI',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onPrimaryContainer,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const Spacer(),
                    if (widget.allowAiGeneration)
                      IconButton(
                        tooltip: 'Regenerate only this question with AI',
                        visualDensity: VisualDensity.compact,
                        onPressed: _aiBusy
                            ? null
                            : () => _regenerateQuestion(questionIndex),
                        icon: isRegenerating
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.refresh, size: 20),
                      ),
                    IconButton(
                      tooltip: 'Delete this question',
                      visualDensity: VisualDensity.compact,
                      onPressed: _aiBusy
                          ? null
                          : () => _deleteQuestion(questionIndex),
                      icon: const Icon(Icons.delete_outline, size: 20),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _questionControllers[questionIndex],
                  enabled: !_aiBusy,
                  decoration: const InputDecoration(
                    labelText: 'Question text',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                if (widget.allowAiGeneration &&
                    _questionControllers[questionIndex].text.trim().isEmpty &&
                    _optionControllers[questionIndex].every(
                      (c) => c.text.trim().isEmpty,
                    ) &&
                    _correctAnswers[questionIndex] == null) ...[
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: _aiBusy
                          ? null
                          : () => _regenerateQuestion(questionIndex),
                      icon: isRegenerating
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.auto_awesome),
                      label: Text('Generate replacement for question ${questionIndex + 1}'),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                for (
                  var optionIndex = 0;
                  optionIndex < _optionCount;
                  optionIndex++
                )
                  _buildOptionRow(
                    context,
                    questionIndex: questionIndex,
                    optionIndex: optionIndex,
                  ),
                const SizedBox(height: 4),
                const Text(
                  'Select the radio button beside the correct option.',
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildOptionRow(
    BuildContext context, {
    required int questionIndex,
    required int optionIndex,
  }) {
    final theme = Theme.of(context);
    final selected = _correctAnswers[questionIndex] == optionIndex;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      padding: const EdgeInsets.symmetric(vertical: 2),
      decoration: BoxDecoration(
        color: selected
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.45)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Radio<int>(
            value: optionIndex,
            groupValue: _correctAnswers[questionIndex],
            onChanged: _aiBusy
                ? null
                : (value) => setState(() {
                    _correctAnswers[questionIndex] = value;
                  }),
          ),
          Expanded(
            child: TextField(
              controller: _optionControllers[questionIndex][optionIndex],
              enabled: !_aiBusy,
              decoration: InputDecoration(
                labelText: 'Option ${String.fromCharCode(65 + optionIndex)}',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReviewList(
    BuildContext context,
    List<QuizQuestionDraft> drafts,
  ) {
    final theme = Theme.of(context);
    return ListView.builder(
      key: const ValueKey('quiz-review-list'),
      itemCount: drafts.length,
      itemBuilder: (context, questionIndex) {
        final question = drafts[questionIndex];
        final isAiQuestion = _aiQuestionIndexes.contains(questionIndex);
        final isRegenerating = _regeneratingIndex == questionIndex;
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        '${questionIndex + 1}. ${question.question}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                    if (isAiQuestion)
                      Icon(
                        Icons.auto_awesome,
                        size: 18,
                        color: theme.colorScheme.primary,
                      ),
                    if (widget.allowAiGeneration)
                      IconButton(
                        tooltip: 'Regenerate this question with AI',
                        visualDensity: VisualDensity.compact,
                        onPressed: _aiBusy
                            ? null
                            : () => _regenerateQuestion(questionIndex),
                        icon: isRegenerating
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.refresh, size: 20),
                      ),
                    IconButton(
                      tooltip: 'Edit this question',
                      visualDensity: VisualDensity.compact,
                      onPressed: _aiBusy
                          ? null
                          : () => setState(() => _reviewing = false),
                      icon: const Icon(Icons.edit_outlined, size: 20),
                    ),
                    IconButton(
                      tooltip: 'Delete this question',
                      visualDensity: VisualDensity.compact,
                      onPressed: _aiBusy
                          ? null
                          : () => _deleteQuestion(
                              questionIndex,
                              leaveReview: true,
                            ),
                      icon: const Icon(Icons.delete_outline, size: 20),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                for (
                  var optionIndex = 0;
                  optionIndex < question.options.length;
                  optionIndex++
                )
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text(
                      '${String.fromCharCode(65 + optionIndex)}. '
                      '${question.options[optionIndex]}'
                      '${optionIndex == question.correctAnswerIndex ? '  ✓ Correct answer' : ''}',
                      style: TextStyle(
                        color: optionIndex == question.correctAnswerIndex
                            ? Colors.green.shade700
                            : null,
                        fontWeight: optionIndex == question.correctAnswerIndex
                            ? FontWeight.w600
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
