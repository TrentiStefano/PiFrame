/// Local state one component keeps between the views of a surface, such as a table's sort or a chart's range.
/// A later revision starts from a [copy].
abstract class SurfaceComponentState {
  bool get isPristine;
  SurfaceComponentState copy();
}
