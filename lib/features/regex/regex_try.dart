import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../core/llm/display_regex_worker.dart';
import '../../core/llm/macro_engine.dart';
import '../../core/llm/regex_service.dart';
import '../../core/models/preset.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/widgets/menu_group.dart';

/// What [script] makes of [text], or null when it took too long.
///
/// Runs wherever the script applies and even while it is off, in the worker
/// the chat uses, so a pattern that hangs is stopped instead of freezing the
/// app. The trial has an id of its own: stopping it does not stop the script.
Future<String?> tryRegex(PresetRegex script, String text) async {
  final trial = script.copyWith(
    id: 'try',
    disabled: false,
    placement: const [],
    minDepth: null,
    maxDepth: null,
    markdownOnly: true,
  );
  if (isRegexScriptStopped(trial)) return null;
  final run = await DisplayRegexWorker.apply(
    [DisplayRegexJob(text: text, placement: 2)],
    [trial],
    RegexApplyContext(
      macroContext: MacroContext(
        charName: 'regex_try_character'.tr(),
        userName: 'regex_try_user'.tr(),
        charId: '',
        sessionId: '',
      ),
    ),
  );
  return run.stopped.isEmpty ? run.results.single.text : null;
}

/// A box to type a message in, with what [script] turns it into below.
class RegexTry extends StatefulWidget {
  final PresetRegex script;

  const RegexTry({super.key, required this.script});

  @override
  State<RegexTry> createState() => _RegexTryState();
}

class _RegexTryState extends State<RegexTry> {
  final _text = TextEditingController();
  Timer? _wait;
  int _run = 0;
  bool _done = false;
  String _tried = '';

  /// Null when the script took too long.
  String? _result;

  @override
  void didUpdateWidget(RegexTry old) {
    super.didUpdateWidget(old);
    if (old.script != widget.script) _schedule();
  }

  @override
  void dispose() {
    _wait?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _schedule() {
    _wait?.cancel();
    if (_text.text.isEmpty) {
      _run++;
      setState(() => _done = false);
      return;
    }
    _wait = Timer(const Duration(milliseconds: 300), _try);
  }

  Future<void> _try() async {
    final run = ++_run;
    final text = _text.text;
    String? result;
    try {
      result = await tryRegex(widget.script, text);
    } catch (_) {
      // The worker could not start: nothing to show.
      return;
    }
    if (!mounted || run != _run) return;
    setState(() {
      _done = true;
      _tried = text;
      _result = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final note = !_done
        ? null
        : result == null
        ? 'regex_try_slow'.tr()
        : result == _tried
        ? 'regex_try_same'.tr()
        : result.isEmpty
        ? 'regex_try_empty'.tr()
        : null;
    return MenuGroup(
      header: 'regex_try'.tr(),
      items: [
        MenuFieldItem(
          label: 'regex_try_text'.tr(),
          placeholder: 'regex_try_hint'.tr(),
          controller: _text,
          keyboardType: TextInputType.multiline,
          minLines: 2,
          maxLines: 6,
          onChanged: (_) => _schedule(),
        ),
        if (_done)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'regex_try_result'.tr(),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: context.cs.onSurface,
                  ),
                ),
                const SizedBox(height: 4),
                SelectableText(
                  note ?? result!,
                  style: TextStyle(
                    fontSize: 15,
                    color: note == null
                        ? context.cs.onSurface
                        : context.cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
