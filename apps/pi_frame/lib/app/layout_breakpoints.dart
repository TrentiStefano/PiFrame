/// Below this width the workspace panel uses the single-pane layout: one pane at a time, chosen with the pane
/// selector (`AppShell`'s workspace panel).
const double kSinglePaneLayoutMaxWidth = 900;

/// Whether a window this wide shows the single-pane layout.
bool isSinglePaneLayout(double width) => width < kSinglePaneLayoutMaxWidth;
