/// OpenSmartBatt — the "tell me more" bottom sheet.
///
/// One sheet shape for every explanation the user opens on purpose: the
/// settings rows' ⓘ (design 0114) and the "how is this measured" explainers
/// (design 0042 §3.9b / 0045 §3.6b), which used to carry their own copy of
/// this frame.
///
/// A bottom sheet rather than a tooltip (0114 Q2): on a phone a tooltip needs
/// a long press that few people know about, and it has no room for more than
/// a line.
library;

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// Show [body] under [title] in a scrollable bottom sheet, at most 85 % of the
/// screen tall. Tapping outside or dragging down closes it.
Future<void> showInfoSheet(
  BuildContext context, {
  required String title,
  required Widget body,
}) {
  final colors = context.colors;
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: colors.panel,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(ctx).size.height * 0.85,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: colors.text,
                ),
              ),
              const SizedBox(height: 16),
              body,
            ],
          ),
        ),
      ),
    ),
  );
}

/// The body text style of an info sheet: muted, generous line height.
TextStyle infoSheetBodyStyle(BuildContext context) =>
    TextStyle(fontSize: 12.5, height: 1.75, color: context.colors.muted);
