# 星芽本机动作接收器

The main application creates `MotionRelay()` and calls `start` on its AppKit main thread after the motion engine is ready. The supplied `(String) -> Bool` callback is invoked on the main thread with a validated `@motion` score or `stop`. Return `true` when the motion engine accepts the action. Call `stop()` on termination. `isListening` and `startupError` expose listener startup status.

Build the sender from `work/Live` before signing the application bundle.

```sh
swiftc -O -DTRACE_SENDER -DPATH_COMPILER HandFormula.swift Motion.swift MotionRelay.swift StarRequest.swift Relay/main.swift -o '星芽.app/Contents/MacOS/XingyaCue'
```

Example invocations from the same directory.

```sh
'星芽.app/Contents/MacOS/XingyaCue' '@motion nod 0 1 0.8 1'
'星芽.app/Contents/MacOS/XingyaCue' '挥右手'
'星芽.app/Contents/MacOS/XingyaCue' 'wave your left hand'
'星芽.app/Contents/MacOS/XingyaCue' 'stop'
```

The standalone sender compiles supported Chinese and English cues locally using the shared `Cue` and `Score` parsers. The wire protocol carries numeric motion scores, a stop action, or a numeric pair for drawing one shape or character. A trace carries a hand selector from 0 to 2 and a validated ID. The ID denotes a local curve, a single Latin letter or digit, or one CJK ideograph. The local sender accepts “用右手在空中写个星字”, “draw a heart with your left hand”, and “画出你的神经活动”. No original text reaches the socket. Both processes validate the payload. The transport is an AF_UNIX stream in a 0700 private Darwin user directory with a 0600 socket and same-user peer credential checks. Each request is bounded to one line, one connection, and a short deadline. No request is saved to disk or replayed. A lock prevents simultaneous listeners. A stale socket left by an interrupted application is removed at its next launch.

If the relay is unavailable, the bundled sender can start the application through `NSWorkspace` without activation and waits up to 15 seconds for its endpoint. Supply `--no-launch` to require an already running relay. The sender never contacts a model or starts voice recognition.

| Exit | Receipt | Meaning |
|---|---|---|
| 0 | `ACCEPTED` | The main-thread application callback accepted the action for execution. |
| 1 | `REJECTED` | The input, deadline or application callback rejected the action. |
| 2 | `UNAVAILABLE` | No trusted relay could be reached, or the invocation was invalid. |
| 3 | `UNCONFIRMED` | The sender could not obtain an application receipt. Delivery may have occurred. |

The receipt acknowledges acceptance by the motion engine. Rendering and motion completion belong to the application's animation system.

## Offline verification

Run `python3 Relay/test.py` from `work/Live`. The test builds the real sender and relay with a mock main-thread receiver in a disposable private directory. The verification passed on the Intel Mac's Apple Swift 5.8.1 compiler.

- Valid score, Chinese hand/wing cues, English cue, and stop produced accepted receipts and the expected numeric command in the receiver. Round trips including process startup measured 15.0–43.1 ms.
- The receiver rejected arbitrary text, multiple lines, embedded NUL, unknown tracks, non-finite values, and oversized input. The sender rejected invalid scores, chat, and negated actions. A callback returning false produced rejection.
- The endpoint directory and socket were 0700 and 0600 respectively. An insecure directory was refused, and another listener could not take over the active endpoint.
- A 3.5-second simulated main-thread stall caused an explicit expiration and discarded an abandoned request without playing either cue.
- Killing the receiver left no deliverable cue. Restarting it restored the endpoint without replay. Graceful stop removed the socket.
