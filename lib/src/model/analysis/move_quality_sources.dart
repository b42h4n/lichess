import 'package:dartchess/dartchess.dart';
import 'package:deep_pick/deep_pick.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lichess_mobile/src/model/common/chess.dart';
import 'package:lichess_mobile/src/model/common/eval.dart';
import 'package:lichess_mobile/src/model/explorer/opening_explorer.dart';
import 'package:lichess_mobile/src/model/explorer/opening_explorer_repository.dart';
import 'package:lichess_mobile/src/network/http.dart';
import 'package:lichess_mobile/src/utils/riverpod.dart';

/// An optional cloud evaluation for the position before the selected move.
/// The analysis engine continues evaluating the selected position independently.
final moveQualityParentEvalProvider = FutureProvider.autoDispose
    .family<CloudEval?, ({Position position, Variant variant})>((ref, request) async {
      await ref.debounce(const Duration(milliseconds: 300));
      final client = ref.read(lichessClientProvider);
      try {
        final eval = await client.readJson(
          lichessUri('/api/cloud-eval', {
            'fen': request.position.fen,
            'multiPv': '2',
            if (request.variant != Variant.standard && request.variant != Variant.fromPosition)
              'variant': request.variant.name,
          }),
          headers: {kQuietRequestHeader: 'true'},
          mapper: (json) {
            final pvs = pick(json, 'pvs')
                .asListOrThrow(
                  (pv) => PvData(
                    moves: pv('moves').asStringOrThrow().split(' ').toIList(),
                    cp: pv('cp').asIntOrNull(),
                    mate: pv('mate').asIntOrNull(),
                  ),
                )
                .toIList();
            if (pvs.isEmpty || (pvs.first.cp == null && pvs.first.mate == null)) return null;
            return CloudEval(
              position: request.position,
              depth: pick(json, 'depth').asIntOrThrow(),
              nodes: pick(json, 'knodes').asIntOrThrow() * 1000,
              pvs: pvs,
            );
          },
        );
        if (ref.mounted) ref.cacheFor(const Duration(minutes: 5));
        return eval;
      } catch (_) {
        // A position may not be present in the cloud, or the device may be offline.
        return null;
      }
    }, name: 'MoveQualityParentEvalProvider');

/// Master games are used for theory, independently of the explorer's selected database.
final moveQualityBookProvider = FutureProvider.autoDispose.family<OpeningExplorerEntry?, String>(
  (ref, fen) async {
    await ref.debounce(const Duration(milliseconds: 300));
    try {
      final entry = await ref
          .read(openingExplorerRepositoryProvider)
          .getMasterDatabase(fen)
          .timeout(const Duration(seconds: 3));
      if (ref.mounted) ref.cacheFor(const Duration(minutes: 5));
      return entry;
    } catch (_) {
      return null;
    }
  },
  name: 'MoveQualityBookProvider',
);
