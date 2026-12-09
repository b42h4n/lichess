import 'package:dartchess/dartchess.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lichess_mobile/src/model/analysis/move_quality.dart';
import 'package:lichess_mobile/src/model/common/eval.dart';
import 'package:lichess_mobile/src/model/common/node.dart';
import 'package:lichess_mobile/src/model/common/uci.dart';

ExternalEval score(int cp) => ExternalEval(cp: cp, mate: null);

CloudEval engineEval(Position position, int cp, List<List<String>> lines, {int? secondCp}) {
  return CloudEval(
    position: position,
    depth: 22,
    nodes: 1000,
    pvs: IList([
      for (var i = 0; i < lines.length; i++)
        PvData(moves: IList(lines[i]), cp: i == 0 ? cp : secondCp),
    ]),
  );
}

void main() {
  group('move quality', () {
    final before = Chess.fromSetup(
      Setup.parseFen('3r2k1/5ppp/8/3p4/2B5/8/5PPP/6K1 w - - 0 1'),
    );
    final sacrifice = Move.parse('c4d5')!;
    final after = before.play(sacrifice);

    test('black blunder: white-centred score must be inverted', () {
      final move = Move.parse('e7e5')!;
      expect(
        classifyMoveQuality(
          evalBefore: score(0),
          evalAfter: score(300),
          playedMove: move,
          moverSide: Side.black,
        ),
        MoveQuality.blunder,
      );
      expect(moveQualityLoss(score(0), score(300), Side.white), 0.0);
      expect(moveQualityLoss(score(0), score(300), Side.black)!, greaterThan(0.20));
    });

    test('a sound net sacrifice in the engine continuation is brilliant', () {
      expect(
        classifyMoveQuality(
          evalBefore: engineEval(before, 0, [
            ['c4d5'],
          ]),
          evalAfter: engineEval(after, 0, [
            ['d8d5', 'g2g3'],
          ]),
          playedMove: sacrifice,
          moverSide: Side.white,
          positionBefore: before,
          positionAfter: after,
        ),
        MoveQuality.brilliant,
      );
    });

    test('a bad sacrifice is a blunder even if it appears in the engine line', () {
      expect(
        classifyMoveQuality(
          evalBefore: engineEval(before, 0, [
            ['c4d5'],
          ]),
          evalAfter: engineEval(after, -500, [
            ['d8d5', 'g2g3'],
          ]),
          playedMove: sacrifice,
          moverSide: Side.white,
          positionBefore: before,
          positionAfter: after,
        ),
        MoveQuality.blunder,
      );
    });

    test('equal or favourable exchanges are not sacrifices', () {
      final position = Chess.fromSetup(
        Setup.parseFen('3r2k1/5ppp/8/3r4/2B5/8/5PPP/6K1 w - - 0 1'),
      );
      final next = position.play(sacrifice);
      expect(
        classifyMoveQuality(
          evalBefore: engineEval(position, 0, [
            ['c4d5'],
          ]),
          evalAfter: engineEval(next, 0, [
            ['d8d5', 'g2g3'],
          ]),
          playedMove: sacrifice,
          moverSide: Side.white,
          positionBefore: position,
          positionAfter: next,
        ),
        MoveQuality.best,
      );
    });

    test('only good move is strong when second line is much worse', () {
      final position = Chess.initial;
      final move = Move.parse('e2e4')!;
      final next = position.play(move);
      expect(
        classifyMoveQuality(
          evalBefore: engineEval(position, 0, [
            ['e2e4'],
            ['d2d4'],
          ], secondCp: -200),
          evalAfter: score(0),
          playedMove: move,
          moverSide: Side.white,
          positionBefore: position,
          positionAfter: next,
        ),
        MoveQuality.strong,
      );
    });

    test('one legal move is never strong or brilliant', () {
      final position = Chess.fromSetup(Setup.parseFen('R6k/6pp/8/8/8/7K/8/1r6 b - - 0 1'));
      final entry = position.legalMoves.entries.firstWhere((entry) => entry.value.isNotEmpty);
      final move = NormalMove(from: entry.key, to: entry.value.squares.first);
      final next = position.play(move);
      expect(
        classifyMoveQuality(
          evalBefore: engineEval(position, 0, [
            [move.uci],
            ['a1a2'],
          ], secondCp: 500),
          evalAfter: score(0),
          playedMove: move,
          moverSide: Side.black,
          positionBefore: position,
          positionAfter: next,
        ),
        MoveQuality.best,
      );
    });

    test('opponent mistake followed by a loss over five percent is missed opportunity', () {
      expect(
        classifyMoveQuality(
          evalBefore: score(0),
          evalAfter: score(-150),
          playedMove: sacrifice,
          moverSide: Side.white,
          previousLoss: 0.11,
        ),
        MoveQuality.missedWin,
      );
      expect(
        classifyMoveQuality(
          evalBefore: score(0),
          evalAfter: score(-500),
          playedMove: sacrifice,
          moverSide: Side.white,
          previousLoss: 0.11,
        ),
        MoveQuality.blunder,
      );
    });

    test('book move takes precedence even without scores', () {
      expect(
        classifyMoveQuality(
          evalBefore: null,
          evalAfter: null,
          playedMove: sacrifice,
          moverSide: Side.white,
          isBookMove: true,
        ),
        MoveQuality.book,
      );
    });

    test('mate probabilities are exact and missing evals are not guessed', () {
      expect(moveQualityWinProbability(cp: null, mate: 2, side: Side.white), 1.0);
      expect(moveQualityWinProbability(cp: null, mate: 2, side: Side.black), 0.0);
      expect(moveQualityWinProbability(cp: null, mate: -2, side: Side.black), 1.0);
      expect(
        classifyMoveQuality(
          evalBefore: score(0),
          evalAfter: null,
          playedMove: sacrifice,
          moverSide: Side.white,
        ),
        isNull,
      );
    });

    test('does not use an evaluation belonging to another position', () {
      final position = Chess.initial;
      final move = Move.parse('e2e4')!;
      final next = position.play(move);
      expect(
        classifyMoveQuality(
          evalBefore: engineEval(next, 0, [
            ['e7e5'],
          ]),
          evalAfter: score(0),
          playedMove: move,
          moverSide: Side.white,
          positionBefore: position,
          positionAfter: next,
        ),
        isNull,
      );
    });

    test('terminal checkmate has a score without an engine PV', () {
      final root = Root.fromPgnMoves('f3 e5 g4 Qh4#').view;
      final path = UciPath.fromUciMoves(['f2f3', 'e7e5', 'g2g4', 'd8h4']);
      expect(qualityForPath(root: root, path: path, parentEval: score(-500)), MoveQuality.excellent);
    });

    test('without a second line a best move is not strong', () {
      final position = Chess.initial;
      final move = Move.parse('e2e4')!;
      expect(
        classifyMoveQuality(
          evalBefore: engineEval(position, 0, [
            ['e2e4'],
          ]),
          evalAfter: score(0),
          playedMove: move,
          moverSide: Side.white,
          positionBefore: position,
          positionAfter: position.play(move),
        ),
        MoveQuality.best,
      );
    });

    test('PGN annotations cannot override the engine scores', () {
      final tree = Root.fromPgnMoves('e4');
      tree.children.first.nags = [4];
      expect(
        qualityForPath(
          root: tree.view,
          path: UciPath.fromUciMoves(['e2e4']),
          parentEval: score(0),
          currentEval: score(0),
        ),
        MoveQuality.excellent,
      );
    });

    test('a book move wins over even a large calculated loss', () {
      expect(
        classifyMoveQuality(
          evalBefore: score(0),
          evalAfter: score(-500),
          playedMove: sacrifice,
          moverSide: Side.white,
          isBookMove: true,
        ),
        MoveQuality.book,
      );
    });

    test('classifies paths using the current, previous and grandparent scores', () {
      final root = Root.fromPgnMoves('e4 e5').view;
      final path = UciPath.fromUciMoves(['e2e4', 'e7e5']);
      expect(
        qualityForPath(
          root: root,
          path: path,
          previousParentEval: score(0),
          parentEval: score(-200),
          currentEval: score(-50),
        ),
        MoveQuality.missedWin,
      );
      expect(qualityForPath(root: root, path: UciPath.empty, isBookMove: true), isNull);
      expect(
        qualityForPath(
          root: root,
          path: UciPath.fromUciMoves(['e2e4', 'e7e5', 'g1f3', 'b8c6']),
          isBookMove: true,
        ),
        isNull,
      );
    });
  });
}
