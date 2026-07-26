import 'package:flutter/material.dart';

/// Result of the bullying rewrite bottom sheet.
enum BullyingRewriteChoice { cancel, sendAnyway, useSuggestion }

class BullyingRewriteResult {
  const BullyingRewriteResult({required this.choice, this.suggestion});

  final BullyingRewriteChoice choice;
  final String? suggestion;
}

/// Material 3 bottom sheet shown when potentially harmful text is detected
/// before send. Reusable for private messages and comments.
Future<BullyingRewriteResult?> showBullyingRewriteSheet({
  required BuildContext context,
  required String originalText,
  required List<String> suggestions,
  String title = 'Potentially Harmful Message',
  String explanation =
      'This message may be offensive. Consider sending a more respectful version.',
}) {
  return showModalBottomSheet<BullyingRewriteResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (sheetContext) {
      return _BullyingRewriteSheetBody(
        originalText: originalText,
        suggestions: suggestions,
        title: title,
        explanation: explanation,
      );
    },
  );
}

class _BullyingRewriteSheetBody extends StatefulWidget {
  const _BullyingRewriteSheetBody({
    required this.originalText,
    required this.suggestions,
    required this.title,
    required this.explanation,
  });

  final String originalText;
  final List<String> suggestions;
  final String title;
  final String explanation;

  @override
  State<_BullyingRewriteSheetBody> createState() =>
      _BullyingRewriteSheetBodyState();
}

class _BullyingRewriteSheetBodyState extends State<_BullyingRewriteSheetBody>
    with SingleTickerProviderStateMixin {
  int? _selectedIndex;
  late final AnimationController _entryController;
  late final Animation<double> _fadeAnimation;
  late final Animation<Offset> _slideAnimation;

  @override
  void initState() {
    super.initState();
    _entryController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );
    _fadeAnimation = CurvedAnimation(
      parent: _entryController,
      curve: Curves.easeOutCubic,
    );
    _slideAnimation =
        Tween<Offset>(begin: const Offset(0, 0.06), end: Offset.zero).animate(
          CurvedAnimation(parent: _entryController, curve: Curves.easeOutCubic),
        );
    _entryController.forward();
  }

  @override
  void dispose() {
    _entryController.dispose();
    super.dispose();
  }

  void _close(BullyingRewriteResult result) {
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return FadeTransition(
      opacity: _fadeAnimation,
      child: SlideTransition(
        position: _slideAnimation,
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 8, 20, 20 + bottomInset),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colorScheme.errorContainer.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(
                      Icons.warning_amber_rounded,
                      color: colorScheme.onErrorContainer,
                      size: 28,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          widget.explanation,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.65,
                  ),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: colorScheme.outlineVariant),
                ),
                child: Text(
                  widget.originalText,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontStyle: FontStyle.italic,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Respectful alternatives',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              ...List.generate(widget.suggestions.length, (index) {
                final suggestion = widget.suggestions[index];
                final selected = _selectedIndex == index;

                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    decoration: BoxDecoration(
                      color: selected
                          ? colorScheme.primaryContainer.withValues(alpha: 0.55)
                          : colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: selected
                            ? colorScheme.primary
                            : colorScheme.outlineVariant,
                        width: selected ? 1.5 : 1,
                      ),
                    ),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => setState(() => _selectedIndex = index),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                selected
                                    ? Icons.radio_button_checked
                                    : Icons.radio_button_off,
                                size: 20,
                                color: selected
                                    ? colorScheme.primary
                                    : colorScheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  suggestion,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    height: 1.35,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _selectedIndex == null
                    ? null
                    : () => _close(
                        BullyingRewriteResult(
                          choice: BullyingRewriteChoice.useSuggestion,
                          suggestion: widget.suggestions[_selectedIndex!],
                        ),
                      ),
                child: const Text('Use Suggestion'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () => _close(
                  const BullyingRewriteResult(
                    choice: BullyingRewriteChoice.sendAnyway,
                  ),
                ),
                child: const Text('Send Anyway'),
              ),
              TextButton(
                onPressed: () => _close(
                  const BullyingRewriteResult(
                    choice: BullyingRewriteChoice.cancel,
                  ),
                ),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
