/// The files `history_screen.dart` was split into (design 0118).
///
/// Several guards read that screen's source and assert that something is NOT
/// in it. A piece that moves out of the file moves out of such a guard's sight,
/// and nothing turns red — so each of those guards checks these files as well.
const List<String> kHistoryScreenPieces = <String>[
  'lib/ui/history/history_row.dart',
  'lib/ui/history/history_trend_card.dart',
  'lib/ui/history/history_device_scope_menu.dart',
];
