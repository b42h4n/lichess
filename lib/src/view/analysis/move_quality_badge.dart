import 'dart:math' as math;

import 'package:dartchess/dartchess.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/analysis/move_quality.dart';
import 'package:lichess_mobile/src/model/analysis/move_quality_sources.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/eval.dart';
import 'package:lichess_mobile/src/model/common/node.dart';
import 'package:lichess_mobile/src/model/common/uci.dart';
import 'package:lichess_mobile/src/model/engine/engine_utils.dart';
import 'package:lichess_mobile/src/model/engine/position_evaluator.dart';
import 'package:lichess_mobile/src/styles/lichess_colors.dart';
import 'package:material_ui/material_ui.dart';

extension MoveQualityDisplay on MoveQuality {
  Color get color => switch (this) {
    .blunder => LichessColors.blunder,
    .missedWin => const Color(0xFFD64F00),
    .mistake => LichessColors.mistake,
    .inaccuracy => LichessColors.inaccuracy,
    .book => const Color(0xFF757575),
    .good => const Color(0xFF7CB342),
    .excellent => const Color(0xFF26A69A),
    .strong => LichessColors.secondary,
    .best => const Color(0xFF2E7D32),
    .brilliant => LichessColors.brag,
  };

  IconData? get icon => switch (this) {
    .book => Icons.menu_book,
    .good || .excellent => Icons.check,
    .best => Icons.star,
    _ => null,
  };
}

/// Offset of the badge within the board, for either board orientation.
Offset moveQualityBadgeOffset({
  required Square square,
  required Side orientation,
  required double boardSize,
  required double badgeSize,
}) {
  final squareSize = boardSize / 8;
  final file = orientation == Side.white ? square.file : 7 - square.file;
  final row = orientation == Side.white ? 7 - square.rank : square.rank;
  return Offset(
    math.min(boardSize - badgeSize, (file + 1) * squareSize - badgeSize),
    row * squareSize,
  );
}

/// A compact annotation placed at the top-right of the moved piece.
class const MoveQualityBadge({
  super.key,
  required final MoveQuality quality,
  final double size = 24,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: quality.label,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: quality.color,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 1),
        ),
        child: quality.icon != null
            ? Icon(quality.icon, size: size * 0.68, color: Colors.white)
            : Text(
                quality.symbol,
                maxLines: 1,
                style: TextStyle(
                  fontSize: size * (quality.symbol.length > 1 ? 0.48 : 0.65),
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                  height: 1,
                ),
              ),
      ),
    );
  }
}

/// Displays the quality of the current move when enough data is available.
class const MoveQualityBadgeForPosition({
  super.key,
  required final ViewRoot root,
  required final UciPath currentPath,
  required final Variant variant,
  required final ClientEval? currentEval,
  required final EngineEvaluationFilters filters,
  required final bool allowCloudEvaluation,
  final double badgeSize = 24,
}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (currentPath.isEmpty) return const SizedBox.shrink();
    final branches = root.branchesOn(currentPath).toList();
    if (branches.length != currentPath.size) return const SizedBox.shrink();
    final branch = branches.last;
    final parent = branches.length >= 2 ? branches[branches.length - 2] : null;
    final grandparent = branches.length >= 3 ? branches[branches.length - 3] : null;
    final parentPosition = parent?.position ?? root.position;
    final grandparentPosition = grandparent?.position ?? root.position;
    final savedParentEval = parent?.eval ?? (parent == null ? root.eval : null);
    final savedPreviousEval = grandparent?.eval ?? (grandparent == null ? root.eval : null) ??
        grandparent?.serverEval;

    // Neighbour searches use the same evaluator with a different path. Watch the unfiltered
    // state for loading, but never treat a neighbour's score as the current position's score.
    final engineState = allowCloudEvaluation
        ? ref.watch(positionEvaluatorProvider(filters.context))
        : null;
    final localEval = engineState?.currentWork?.path == currentPath ? engineState?.eval : null;
    final liveEval =
        localEval?.threatMode == false && localEval?.position.fen == branch.position.fen
        ? localEval
        : null;
    final savedCurrentEval = currentEval?.position.fen == branch.position.fen ? currentEval : null;
    final branchEval = branch.eval?.position.fen == branch.position.fen ? branch.eval : null;
    final afterEval =
        pickBestClientEval(localEval: liveEval, savedEval: savedCurrentEval) ?? branchEval;

    final parentCloud = allowCloudEvaluation && savedParentEval == null
        ? ref.watch(moveQualityParentEvalProvider((position: parentPosition, variant: variant)))
        : null;
    final afterCloud = allowCloudEvaluation && afterEval == null && !branch.position.isGameOver
        ? ref.watch(moveQualityParentEvalProvider((position: branch.position, variant: variant)))
        : null;
    final previousCloud = allowCloudEvaluation && parent != null && savedPreviousEval == null
        ? ref.watch(moveQualityParentEvalProvider((position: grandparentPosition, variant: variant)))
        : null;
    final bookEntry = variant == Variant.standard || variant == Variant.fromPosition
        ? ref.watch(moveQualityBookProvider(parentPosition.fen))
        : null;

    final quality = bookEntry?.isLoading == true
        ? null
        : qualityForPath(
            root: root,
            path: currentPath,
            parentEval: parentCloud?.value,
            currentEval: afterEval ?? afterCloud?.value,
            previousParentEval: previousCloud?.value,
            isBookMove: isBookMoveFromExplorer(bookEntry?.value, branch.sanMove.move),
          );
    if (quality != null) return MoveQualityBadge(quality: quality, size: badgeSize);

    final loading = engineState?.isComputing == true ||
        parentCloud?.isLoading == true ||
        afterCloud?.isLoading == true ||
        previousCloud?.isLoading == true ||
        bookEntry?.isLoading == true;
    return Semantics(
      label: loading ? 'Analyzing move' : 'Move quality unavailable: missing engine scores',
      child: Container(
        width: badgeSize,
        height: badgeSize,
        decoration: const BoxDecoration(color: Color(0xCC333333), shape: BoxShape.circle),
        child: Icon(
          loading ? Icons.more_horiz : Icons.cloud_off,
          size: badgeSize * 0.65,
          color: Colors.white,
        ),
      ),
    );
  }
}
