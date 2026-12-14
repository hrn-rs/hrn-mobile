import 'dart:async';

import 'pipe.dart';
import 'routes.dart';

class RaceWin {
  const RaceWin(this.route, this.pipe);
  final HostRoute route;
  final RecordPipe pipe;
}

class RaceFailed implements Exception {
  const RaceFailed(this.errors);
  final Map<HostRoute, Object> errors;

  @override
  String toString() => 'RaceFailed(${errors.length} routes)';
}

/// Races WebSocket opens (spec 7.2): the next route starts 300 ms after the previous one or
/// as soon as it fails, never more than 2 in flight; the first open wins and the rest are
/// closed before any ClientHello goes out.
class RouteRacer {
  RouteRacer(
    this.open, {
    this.stagger = const Duration(milliseconds: 300),
    this.directTimeout = const Duration(milliseconds: 1500),
    this.relayTimeout = const Duration(seconds: 8),
    this.maxInFlight = 2,
  });

  final PipeOpener open;
  final Duration stagger;
  final Duration directTimeout;
  final Duration relayTimeout;
  final int maxInFlight;

  Duration timeoutFor(HostRoute r) => r.kind == RouteKind.relay ? relayTimeout : directTimeout;

  Future<RaceWin> race(List<HostRoute> order) {
    if (order.isEmpty) return Future.error(const RaceFailed({}));
    final done = Completer<RaceWin>();
    final errors = <HostRoute, Object>{};
    var next = 0;
    var inFlight = 0;
    Timer? staggerTimer;

    void launch() {
      if (done.isCompleted || next >= order.length || inFlight >= maxInFlight) return;
      final route = order[next++];
      inFlight++;
      staggerTimer?.cancel();
      staggerTimer = Timer(stagger, launch);
      var settled = false;
      void fail(Object e) {
        if (settled) return;
        settled = true;
        inFlight--;
        errors[route] = e;
        if (done.isCompleted) return;
        if (next >= order.length && inFlight == 0) {
          staggerTimer?.cancel();
          done.completeError(RaceFailed(errors));
        } else {
          launch();
        }
      }

      final deadline = Timer(timeoutFor(route), () => fail(TimeoutException('open', timeoutFor(route))));
      open(route.url).then(
        (pipe) {
          deadline.cancel();
          if (settled || done.isCompleted) {
            if (!settled) {
              settled = true;
              inFlight--;
            }
            unawaited(pipe.close());
            return;
          }
          settled = true;
          inFlight--;
          staggerTimer?.cancel();
          done.complete(RaceWin(route, pipe));
        },
        onError: (Object e) {
          deadline.cancel();
          fail(e);
        },
      );
    }

    launch();
    return done.future;
  }
}
