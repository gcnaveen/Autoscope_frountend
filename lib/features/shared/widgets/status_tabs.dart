import 'package:flutter/material.dart';

import '../utils/request_status.dart';

/// "All" plus one chip per status that has jobs. [selected] null = All.
class StatusTabs extends StatelessWidget {
  final Map<String, int> counts;
  final String? selected;
  final ValueChanged<String?> onSelected;

  const StatusTabs({
    super.key,
    required this.counts,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final total = counts.values.fold<int>(0, (a, b) => a + b);

    Widget chip(String? key, String label, int count) => ChoiceChip(
          label: Text('$label ($count)'),
          selected: selected == key,
          showCheckmark: false,
          onSelected: (_) => onSelected(key),
        );

    return Align(
      alignment: Alignment.centerLeft,
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          chip(null, 'All', total),
          for (final e in counts.entries) chip(e.key, requestStatusLabel(e.key), e.value),
        ],
      ),
    );
  }
}
