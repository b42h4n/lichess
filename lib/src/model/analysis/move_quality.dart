import 'dart:math' as math;

import 'package:dartchess/dartchess.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/eval.dart';
import 'package:lichess_mobile/src/model/common/node.dart';
import 'package:lichess_mobile/src/model/common/uci.dart';
import 'package:lichess_mobile/src/model/explorer/opening_explorer.dart';

// All winning-chance thresholds are fractions: 0.20 means 20 percentage points.
const kMoveQualityBlunderLoss = 0.20;
const kMoveQualityMistakeLoss = 0.10;
const kMoveQualityInaccuracyLoss = 0.05;
const kMoveQualityNearBestLoss = 0.02;
const kMoveQualityStrongGap = 0.12;
const kMoveQualityBrilliantMinAfter = 0.45;
const kMoveQualityBrilliantMaxBefore = 0.93;

enum MoveQuality {
  blunder,
  missedWin,
  mistake,
  inaccuracy,
  book,
  good,
  excellent,
  strong,
  best,
  brilliant;

  String get label => switch (this) {
    .blunder => 'Blunder',
    .missedWin => 'Missed opportunity',
    .mistake => 'Mistake',
    .inaccuracy => 'Inaccuracy',
    .book => 'Book move',
    .good => 'Good move',
    .excellent => 'Excellent move',
    .strong => 'Strong move',
    .best => 'Best move',
    .brilliant => 'Brilliant move',
  };

  String get symbol => switch (this) {
    .blunder => '??',
    .missedWin => 'X',
    .mistake => '?',
    .inaccuracy => '?!',
    .book => '',
    .good => '',
    .excellent => '',
    .strong => '!',
    .best => '',
    .brilliant => '!!',
  };
}

bool _hasEval(Eval? eval) {
  if (eval == null || (eval is ClientEval && eval.pvs.isEmpty)) return false;
  if (eval.mate == 0) return false;
  return eval.cp != null || eval.mate != null;
}

/// Convert a white-perspective engine score to a probability for [side].
/// A score of mate zero represents checkmate of the side to move and cannot be
/// interpreted without the position, so callers must resolve terminal positions first.
double moveQualityWinProbability({required int? cp, required int? mate, required Side side}) {
  if (mate != null) {
    final whiteWins = mate > 0;
    return (side == Side.white) == whiteWins ? 1.0 : 0.0;
  }
  final povCp = (cp ?? 0) * (side == Side.white ? 1 : -1);
  return 1 / (1 + math.exp(-0.00368208 * povCp));
}

double? moveQualityLoss(Eval? before, Eval? after, Side mover) {
  if (!_hasEval(before) || !_hasEval(after)) return null;
  final winBefore = moveQualityWinProbability(cp: before!.cp, mate: before.mate, side: mover);
  final winAfter = moveQualityWinProbability(cp: after!.cp, mate: after.mate, side: mover);
  return math.max(0.0, winBefore - winAfter);
}

/// Classify from engine scores only, except the explicit opening-book flag.
/// [previousLoss] is the preceding opponent move's loss, in probability points.
/// [positionBefore] and [positionAfter] are necessary for sacrifice/forced-move detection.
MoveQuality? classifyMoveQuality({
  required Eval? evalBefore,
  required Eval? evalAfter,
  required Move playedMove,
  required Side moverSide,
  Position? positionBefore,
  Position? positionAfter,
  double? previousLoss,
  bool requiresPreviousLoss = false,
  bool isBookMove = false,
}) {
  if (isBookMove) return .book;
  if (positionBefore != null && positionBefore.turn != moverSide) return null;
  if (positionBefore != null &&
      positionAfter != null &&
      (!positionBefore.isLegal(playedMove) ||
          positionBefore.play(playedMove).fen != positionAfter.fen)) {
    return null;
  }
  if (positionBefore != null &&
      evalBefore is ClientEval &&
      evalBefore.position.fen != positionBefore.fen) {
    return null;
  }
  if (positionAfter != null &&
      evalAfter is ClientEval &&
      evalAfter.position.fen != positionAfter.fen) {
    return null;
  }
  final loss = moveQualityLoss(evalBefore, evalAfter, moverSide);
  if (loss == null) return null;

  if (loss > kMoveQualityBlunderLoss) return .blunder;
  // Without the preceding score, a mistake cannot be distinguished from a missed opportunity.
  if (loss > kMoveQualityInaccuracyLoss && requiresPreviousLoss && previousLoss == null) {
    return null;
  }
  if (loss > kMoveQualityInaccuracyLoss &&
      previousLoss != null &&
      previousLoss > kMoveQualityMistakeLoss) {
    return .missedWin;
  }
  if (loss > kMoveQualityMistakeLoss) return .mistake;
  if (loss > kMoveQualityInaccuracyLoss) return .inaccuracy;

  final before = evalBefore!;
  final after = evalAfter!;
  final beforeWin = moveQualityWinProbability(cp: before.cp, mate: before.mate, side: moverSide);
  final afterWin = moveQualityWinProbability(cp: after.cp, mate: after.mate, side: moverSide);
  final bestMove = switch (before) {
    ClientEval() => before.bestMove?.uci,
    ExternalEval() => before.bestMove,
  };
  final isBest = bestMove != null && normalizeUci(bestMove) == normalizeUci(playedMove.uci);
  final nearBest = loss < kMoveQualityNearBestLoss;

  // Material and forced-move rules are meaningful for ordinary chess positions.
  final ordinaryChess = positionBefore?.rule == Rule.chess && positionAfter?.rule == Rule.chess;
  final canJudgeChoices = ordinaryChess && _hasMultipleLegalMoves(positionBefore!);
  if (nearBest &&
      canJudgeChoices &&
      beforeWin < kMoveQualityBrilliantMaxBefore &&
      afterWin > kMoveQualityBrilliantMinAfter &&
      _isRealSacrifice(positionBefore!, positionAfter!, moverSide, after)) {
    return .brilliant;
  }

  if (nearBest && canJudgeChoices && before is ClientEval && before.pvs.length >= 2) {
    final second = before.pvs[1];
    if (second.mate != 0 &&
        (second.cp != null || second.mate != null) &&
        beforeWin - moveQualityWinProbability(cp: second.cp, mate: second.mate, side: moverSide) >
            kMoveQualityStrongGap) {
      return .strong;
    }
  }
  if (isBest) return .best;
  if (loss < kMoveQualityNearBestLoss) return .excellent;
  return .good;
}

bool _hasMultipleLegalMoves(Position position) {
  return position.legalMoves.values.fold<int>(0, (count, squares) => count + squares.size) > 1;
}

int _material(Position position, Side side) {
  const values = {
    Role.pawn: 1,
    Role.knight: 3,
    Role.bishop: 3,
    Role.rook: 5,
    Role.queen: 9,
  };
  return values.entries.fold<int>(
    0,
    (total, entry) => total + position.board.piecesOf(side, entry.key).size * entry.value,
  );
}

/// Compare material before the move with the position 2–3 plies into the
/// engine's principal variation after it. Require a net material deficit, not
/// just a piece traded for an equivalent amount of opposing material.
bool _isRealSacrifice(Position before, Position after, Side mover, Eval evalAfter) {
  if (evalAfter is! ClientEval || evalAfter.pvs.isEmpty) return false;
  final moves = evalAfter.pvs.first.moves;
  if (moves.length < 2) return false;
  var continuation = after;
  for (final uci in moves.take(3)) {
    final move = Move.parse(uci);
    if (move == null || !continuation.isLegal(move)) return false;
    continuation = continuation.play(move);
  }
  final ownLost = _material(before, mover) - _material(continuation, mover);
  final opponentLost = _material(before, mover.opposite) - _material(continuation, mover.opposite);
  return ownLost > 0 && ownLost > opponentLost;
}

/// A terminal position has a known score even when Stockfish supplies no PV.
Eval? _terminalEval(Position position) {
  final outcome = position.outcome;
  if (outcome == null) return null;
  return switch (outcome.winner) {
    Side.white => const ExternalEval(cp: null, mate: 1),
    Side.black => const ExternalEval(cp: null, mate: -1),
    null => const ExternalEval(cp: 0, mate: null),
  };
}

/// Classify the move at [path], never using NAGs or textual judgments as scores.
MoveQuality? qualityForPath({
  required ViewRoot root,
  required UciPath path,
  Eval? parentEval,
  Eval? currentEval,
  Eval? previousParentEval,
  bool isBookMove = false,
}) {
  if (path.isEmpty) return null;
  final branches = root.branchesOn(path).toList();
  if (branches.length != path.size) return null;
  final branch = branches.last;
  final parent = branches.length >= 2 ? branches[branches.length - 2] : null;
  final beforePosition = parent?.position ?? root.position;
  final before =
      parent?.eval ?? (parent == null ? root.eval : null) ?? parentEval ?? parent?.serverEval;
  final after = _terminalEval(branch.position) ?? currentEval ?? branch.eval ?? branch.serverEval;

  double? previousLoss;
  if (parent != null) {
    final grandparent = branches.length >= 3 ? branches[branches.length - 3] : null;
    final previousBefore = grandparent?.eval ?? grandparent?.serverEval ??
        (grandparent == null ? root.eval : null) ?? previousParentEval;
    previousLoss = moveQualityLoss(previousBefore, before, parent.position.turn.opposite);
  }

  return classifyMoveQuality(
    evalBefore: before,
    evalAfter: after,
    playedMove: branch.sanMove.move,
    moverSide: branch.position.turn.opposite,
    positionBefore: beforePosition,
    positionAfter: branch.position,
    previousLoss: previousLoss,
    requiresPreviousLoss: parent != null,
    isBookMove: isBookMove,
  );
}

bool isBookMoveFromExplorer(OpeningExplorerEntry? entry, Move playedMove) {
  if (entry == null) return false;
  final uci = normalizeUci(playedMove.uci);
  return entry.moves.any((move) => normalizeUci(move.uci) == uci);
}
