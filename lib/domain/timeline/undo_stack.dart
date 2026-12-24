import '../../core/constants/editor_constants.dart';
import '../models/project.dart';

/// Fixed-capacity immutable snapshot stack supporting fast Undo / Redo.
class UndoStack {
  UndoStack({this.maxStates = EditorConstants.maxUndoStates});

  final int maxStates;
  final List<CutkelProject> _undo = <CutkelProject>[];
  final List<CutkelProject> _redo = <CutkelProject>[];

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  int get undoCount => _undo.length;
  int get redoCount => _redo.length;

  /// Records [previous] state before applying a user mutation.
  void push(CutkelProject previous) {
    _undo.add(previous);
    if (_undo.length > maxStates) {
      _undo.removeAt(0);
    }
    _redo.clear();
  }

  /// Pops the previous state, pushing [current] onto the redo stack.
  CutkelProject? undo(CutkelProject current) {
    if (_undo.isEmpty) return null;
    final previous = _undo.removeLast();
    _redo.add(current);
    return previous;
  }

  /// Pops the next redo state, pushing [current] onto the undo stack.
  CutkelProject? redo(CutkelProject current) {
    if (_redo.isEmpty) return null;
    final next = _redo.removeLast();
    _undo.add(current);
    return next;
  }

  void clear() {
    _undo.clear();
    _redo.clear();
  }
}
