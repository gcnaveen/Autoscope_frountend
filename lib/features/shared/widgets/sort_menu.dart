import 'package:flutter/material.dart';

/// One way to order a list: its label and how to compare two items.
class SortOption<T> {
  final String label;
  final int Function(T a, T b) compare;
  const SortOption(this.label, this.compare);
}

/// Sorts a copy of [items] by [option]. Equal items keep their order.
List<T> sortedBy<T>(Iterable<T> items, SortOption<T> option) {
  final indexed = items.toList().asMap().entries.toList()
    ..sort((a, b) {
      final c = option.compare(a.value, b.value);
      return c != 0 ? c : a.key.compareTo(b.key);
    });
  return [for (final e in indexed) e.value];
}

/// Compares dates with missing ones always last.
int compareDates(DateTime? a, DateTime? b, {bool newestFirst = false}) {
  if (a == null && b == null) return 0;
  if (a == null) return 1;
  if (b == null) return -1;
  return newestFirst ? b.compareTo(a) : a.compareTo(b);
}

/// Compares text A–Z, ignoring case, with empty values last.
int compareText(String a, String b) {
  final x = a.trim().toLowerCase(), y = b.trim().toLowerCase();
  if (x.isEmpty && y.isEmpty) return 0;
  if (x.isEmpty) return 1;
  if (y.isEmpty) return -1;
  return x.compareTo(y);
}

/// "Sort: Newest first ▾" button that opens the list of [options].
class SortMenu<T> extends StatelessWidget {
  final List<SortOption<T>> options;
  final int selected;
  final ValueChanged<int> onSelected;

  const SortMenu({super.key, required this.options, required this.selected, required this.onSelected});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PopupMenuButton<int>(
      tooltip: 'Sort',
      initialValue: selected,
      onSelected: onSelected,
      position: PopupMenuPosition.under,
      itemBuilder: (_) => [
        for (var i = 0; i < options.length; i++)
          PopupMenuItem<int>(
            value: i,
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  child: i == selected ? Icon(Icons.check, size: 18, color: scheme.primary) : null,
                ),
                Text(options[i].label),
              ],
            ),
          ),
      ],
      child: Container(
        // Same height as the outlined buttons next to it (denser on desktop).
        height: 40 + Theme.of(context).visualDensity.vertical * 4,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: scheme.outline),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.sort, size: 18, color: scheme.primary),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'Sort: ${options[selected].label}',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w500),
              ),
            ),
            Icon(Icons.arrow_drop_down, color: scheme.primary),
          ],
        ),
      ),
    );
  }
}
