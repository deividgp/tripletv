import 'package:flutter/material.dart';

/// Shared pieces of the settings-type pages (Ajustes, VPN, Copia y
/// sincronización, Filtros, Addons), so they line up and read the same.
///
/// Everything is inset 16 like a ListTile's content, so headings, notes and
/// rows share one left edge, and the column stops at [kSettingsMaxWidth]:
/// on a wide screen switches stay near their labels and notes keep a
/// readable line length.
const kSettingsMaxWidth = 960.0;

/// The scrolling body of a settings page.
class SettingsBody extends StatelessWidget {
  final List<Widget> children;
  final EdgeInsets padding;
  const SettingsBody({super.key, required this.children, this.padding = const EdgeInsets.fromLTRB(24, 8, 24, 40)});

  @override
  Widget build(BuildContext context) => ListView(
    padding: padding,
    children: [
      Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kSettingsMaxWidth),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        ),
      ),
    ],
  );
}

/// Heading of a group of rows: small, in the accent colour, more space above
/// than below so it belongs to what follows.
class SettingsSection extends StatelessWidget {
  final String title;
  final bool first;
  const SettingsSection(this.title, {super.key, this.first = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, first ? 8 : 28, 16, 6),
      child: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

/// Explanatory text between rows.
class SettingsNote extends StatelessWidget {
  final String text;
  const SettingsNote(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    child: Text(text, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Colors.white70, height: 1.45)),
  );
}

/// One option of [showChoiceDialog].
class Choice<T> {
  final T value;
  final String label;
  final String? description;
  const Choice(this.value, this.label, [this.description]);
}

/// Picks one of a few options, the current one marked and focused (the
/// remote starts on it). Null when dismissed.
Future<T?> showChoiceDialog<T>(BuildContext context, String title, List<Choice<T>> options, T current) {
  return showDialog<T>(
    context: context,
    builder: (context) {
      final scheme = Theme.of(context).colorScheme;
      return SimpleDialog(
        title: Text(title),
        contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 16),
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final o in options)
                  ListTile(
                    autofocus: o.value == current,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    leading: Icon(
                      o.value == current ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                      color: o.value == current ? scheme.primary : null,
                    ),
                    title: Text(o.label),
                    subtitle: o.description == null ? null : Text(o.description!),
                    onTap: () => Navigator.pop(context, o.value),
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );
}
