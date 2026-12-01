import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('viewer preserves sharp pixel-art scaling for received frames', () {
    final source = File('assets/emulator/index.html').readAsStringSync();

    expect(
      source,
      contains('object-fit:contain;image-rendering:pixelated;background:#000'),
    );
    expect(
      source,
      contains('function createPixelPerfectViewerRenderer(canvas)'),
    );
    expect(source, contains("canvas.getContext('webgl'"));
    expect(source, contains('gl.NEAREST'));
    expect(source, contains('window.devicePixelRatio'));
    expect(source, contains('renderer.render(bitmap)'));
  });

  test(
    'media transport publishes libretro PCM as a non-microphone audio track',
    () {
      final source = File('assets/emulator/index.html').readAsStringSync();

      expect(source, contains('createMediaStreamDestination'));
      expect(source, contains('getAudioTracks'));
      expect(source, contains('audioPublication'));
      expect(source, contains('audioPublishedFrames'));
      expect(source, isNot(contains('getUserMedia(')));
    },
  );

  test('output probe exposes the PCM publication health', () {
    final source = File('assets/emulator/index.html').readAsStringSync();

    expect(
      source,
      contains(
        'publishedFrames: probe && Number(probe.audioPublishedFrames) || 0',
      ),
    );
    expect(
      source,
      contains('trackReady: probe && probe.audioTrackReady === true'),
    );
    expect(
      source,
      contains('contextState: probe && probe.audioContextState || null'),
    );
    expect(source, contains('audioPublishCallbackDiscontinuities'));
    expect(source, contains('audioPublishScheduleUnderruns'));
    expect(source, contains('scheduleHorizon: context.currentTime + 0.12'));
    expect(
      source,
      contains('var minimumScheduleLeadSeconds = 0.005'),
      reason:
          'Audio scheduling must preserve the PCM timeline across normal '
          'callback jitter instead of resetting every buffer against now.',
    );
    expect(source, contains('var recoveryScheduleLeadSeconds = 0.12'));
      expect(source, contains('audioPublishPcmEnergy'));
      expect(source, contains('publisherPcmRms'));
      expect(source, contains('publisherRemoteAudioPacketsLost'));
      expect(source, contains('webRtcDataAdaptiveUntil'));
    expect(source, contains('refreshPublisherAudioPressure'));
    expect(
      source,
      isNot(
        contains(
          'if (publication.scheduleHorizon > now + 0.08) {\n'
          '                publication.scheduleHorizon = now + 0.12;',
        ),
      ),
      reason:
          'The old 80ms ceiling is lower than the initial 120ms lead, so it '
          'resets every callback and turns scheduling jitter into playout gaps.',
    );
  });

  test('data transport sends source-accurate Float32 PCM packets', () {
    final source = File('assets/emulator/index.html').readAsStringSync();

    expect(source, contains("'host4-core-audio'"));
    expect(
      source,
      contains("'host4-core-audio', { ordered: true }"),
      reason: 'PCM audio must preserve every sample independently of the lossy video channel.',
    );
    expect(source, contains('function publishPcmAudio(left, right, frameCount)'));
    expect(source, contains('var pcmBatchFrames = 1920'));
    expect(source, contains('function createPublisherAudioPeer(peerState)'));
    expect(source, contains('payload: { pcmAudio: true, description:'));
    expect(source, contains('if (payload.pcmAudio === true)'));
    expect(source, contains('packet.setFloat32'));
    expect(source, contains('pcmSequence'));
    expect(source, contains('pcmPacketGaps'));
    expect(source, contains('pcmPeerDrops'));
    expect(source, contains('function scheduleRemotePcmAudio(packet)'));
    expect(source, contains('createBuffer(2, frameCount, 48000)'));
    expect(
      source,
      contains(
        'dataProbe.webRtcPcmAudioSender = publishPcmAudio;\n'
        '              dataProbe.webRtcPcmAudioActive = true;',
      ),
      reason: 'PCM must reserve the shared SCTP link from stale PNG frames.',
    );
    expect(source, contains('probe.webRtcPcmAudioActive === true ? 66'));
    expect(source, contains('var androidReceiver = /Android/i.test(navigator.userAgent)'));
    expect(source, contains('var targetScheduleLeadSeconds = androidReceiver ? 0.12 : 0.08'));
    expect(source, contains('var maximumScheduleLeadSeconds = androidReceiver ? 0.24 : 0.16'));
    expect(source, contains('pcmArrivalP95Ms'));
    expect(source, contains('pcmScheduleP95Ms'));
    expect(source, contains('videoDecodeRenderP95Ms'));
    expect(
      source,
      contains('if (state.transport === \'data\') return;'),
      reason: 'The data transport must never attach an Opus MediaStream track.',
    );
  });

  test(
    'viewer automatically plays the received audio as part of its media session',
    () {
      final source = File('assets/emulator/index.html').readAsStringSync();

      expect(
        source,
        contains('video.muted = false;\n            var play = video.play();'),
      );
      expect(source, contains("reportViewerAudio('audio_playing')"));
      expect(source, contains('audio_play_blocked'));
      expect(source, contains('audio_track_ended'));
      expect(source, contains("webrtc_audio_stats"));
      expect(source, contains('concealedSamples'));
      expect(source, contains('silentConcealedSamples'));
      expect(source, contains('packetsLost'));
      expect(source, contains("audio_track_after_answer"));
      expect(source, isNot(contains('viewer.audio_resume_button')));
      expect(source, isNot(contains('继续声音')));
    },
  );

  test('data-channel frames remain below the remote media layer', () {
    final source = File('assets/emulator/index.html').readAsStringSync();

    expect(source, contains('z-index:2147483646'));
  });

  test('positive debug capture pacing throttles data frames too', () {
    final source = File('assets/emulator/index.html').readAsStringSync();

    expect(source, contains('probe.webRtcDataLastSentAt'));
    expect(source, contains('dataFrameMinimumInterval'));
  });

  test('audio loss temporarily paces only the data-channel video path', () {
    final source = File('assets/emulator/index.html').readAsStringSync();

    expect(source, contains('webRtcDataAdaptiveIntervalMs = 66'));
    expect(source, contains('now < Number(probe.webRtcDataAdaptiveUntil)'));
    expect(source, contains('Promise.all(publisherPeers.map(function (peer)'));
  });

  test('publisher requests a high-quality audio sender budget', () {
    final source = File('assets/emulator/index.html').readAsStringSync();

    expect(source, contains('function configurePublisherAudioSender(sender)'));
    expect(source, contains('parameters.encodings[0].maxBitrate = 128000'));
    expect(source, contains('configurePublisherAudioSender(sender)'));
  });

  test('stopping a publisher detaches its PCM audio-track callback', () {
    final source = File('assets/emulator/index.html').readAsStringSync();

    expect(
      source,
      contains('probe.webRtcOnAudioTrack = null'),
      reason:
          'A stopped publisher must not leave its old peer/session closure '
          'reachable from the libretro PCM publisher.',
    );
    expect(source, contains('state.audioStream.getTracks().forEach'));
  });

  test('stopping a viewer detaches the audible remote media immediately', () {
    final source = File('assets/emulator/index.html').readAsStringSync();

    expect(source, contains('state.remoteStream.getTracks().forEach'));
    expect(source, contains('state.video.pause()'));
    expect(source, contains('state.video.srcObject = null'));
    expect(source, contains('state.remoteFrameCanvas.parentNode.removeChild'));
  });

  test('viewer peer departure closes its independent audio resources', () {
    final source = File('assets/emulator/index.html').readAsStringSync();

    expect(source, contains('if (state.audioPeer) state.audioPeer.close()'));
    expect(source, contains('state.audioPeer = null'));
    expect(source, contains('state.remoteAudioContext.close()'));
  });

  test(
    'WebRTC capture canvas is independent from the rate-limited Flutter preview',
    () {
      final source = File('assets/emulator/index.html').readAsStringSync();

      expect(source, contains('probe.webRtcCaptureCanvas'));
      expect(source, contains('probe.webRtcCaptureTrack.requestFrame'));
      expect(source, contains('publisherProbe.webRtcEnabled = true'));
      expect(source, contains('probe.webRtcEnabled === true'));
      expect(source, contains('transportCapturedFrames'));
      expect(source, contains('Number(probe.webRtcCapturedFrames)'));
      expect(source, contains("webrtc_video_stats"));
      expect(source, contains('framesPerSecond'));
      expect(source, contains('maxFramerate = 60'));
      expect(source, contains('webRtcCaptureTimerActive'));
      expect(
        source,
        contains('state.captureInFlight'),
        reason:
            'The default media path must allow at most one requested canvas '
            'frame to wait for the encoder. Otherwise WKWebView can retain a '
            'stale pre-RTP capture FIFO that RTP statistics cannot observe.',
      );
      expect(source, contains('state.captureSender.getStats()'));
      expect(source, contains('probe.webRtcFrameDirty = true'));
      expect(source, contains('playoutDelayHint = 0'));
      expect(source, contains('webRtcLastRequestedAt'));
      expect(
        source,
        contains('state.stream = probeCanvas.captureStream(0)'),
        reason:
            'The release path must be driven by fresh Core callbacks rather '
            'than WebKit\'s autonomous captureStream frame FIFO.',
      );
      expect(source, contains('webRtcLatencyProbeEnabled'));
      expect(source, contains('var markerWidth = 256'));
      expect(
        source,
        contains('128 + markerBit * 4'),
        reason:
            'The timestamp follows the magic in the same source row so the '
            'optical probe survives native video rotation and cropping.',
      );
      expect(
        source,
        contains('0xA55A3CC3'),
        reason:
            'The debug-only optical latency marker needs a 16-bit preamble so '
            'a scaled, encoded frame cannot be mistaken for arbitrary game art.',
      );
      expect(source, contains('visualLatencyP95Ms'));
      expect(
        source,
        contains('function signalPublisherOffer(peerState, reason)'),
      );
      expect(
        source,
        contains("config.webRtcTransport === 'data' ? 'data' : 'media'"),
      );
      expect(source, contains("webrtc_transport_selected"));
      expect(source, contains("host4-core-frames"));
      expect(source, contains("'initial_data_channel_ready'"));
      expect(source, contains("state.transport === 'data'"));
      expect(source, contains('createPublisherDataChannel(peerState)'));
      expect(source, contains("webrtc_data_stats"));
      expect(source, contains("webrtc_data_frame"));
      expect(
        source,
        contains('function decodeLatestDataFrame()'),
        reason:
            'The data-channel viewer must decode only its newest pending frame; '
            'parallel decodes can paint an older game state after a newer one.',
      );
      expect(source, contains('state.pendingDataFrame = frame.data'));
      expect(source, contains('state.dataFrameDecoding = true'));
      expect(
        source,
        contains(
          "state.dataFirstFrameReported = false;\n"
          "              var canvas = document.createElement('canvas');",
        ),
        reason:
            'A reconnected data channel must report its first rendered frame '
            'again. Otherwise a recoverable peer failure leaves Flutter\'s '
            'waiting overlay over a live game image.',
      );
      expect(
        source,
        contains(
          "state.transport === 'data' &&\n"
          "                  peer.connectionState === 'connected' &&\n"
          "                  state.dataFramesReceived > 0",
        ),
        reason:
            'A recoverable transport failure can reuse the same data channel. '
            'When it reconnects after frames were already rendered, Flutter '
            'needs an explicit frame-ready event to remove its error cover.',
      );
      expect(source, contains("'initial_peer_ready'"));
      expect(source, contains('function closePublisherPeer(remotePeerId)'));
      expect(
        source,
        contains('if (probe.webRtcEnabled === true) return;'),
        reason:
            'A WebRTC publisher must not also PNG/Base64 every Core frame over '
            'the Flutter bridge; that duplicate path adds avoidable latency.',
      );
      expect(source, contains('requestVideoFrameCallback'));
      expect(source, isNot(contains('var isWebRtcPublisher = webRtcPreview')));
      expect(source, contains('probe.flutterPreviewLastAt'));
      expect(
        source.indexOf('probe.webRtcCaptureCanvas'),
        lessThan(source.indexOf('probe.flutterPreviewLastAt')),
        reason:
            'The WebRTC frame must be written before the preview throttle can return.',
      );
    },
  );

  test(
    'publisher owns join-order player slots and ignores remote player ids',
    () {
      final source = File('assets/emulator/index.html').readAsStringSync();

      expect(source, contains('function allocateRemotePlayerSlot(peerState)'));
      expect(source, contains('function releaseRemotePlayerSlot(peerState)'));
      expect(
        source,
        contains('function dispatchRemoteInput(event, peerState)'),
      );
      expect(source, contains('player: peerState.playerSlot'));
      expect(source, contains('assignedPlayerSlot: null'));
      expect(
        source,
        contains(
          'state.assignedPlayerSlot = Number.isInteger(metadata.playerSlot)',
        ),
      );
      expect(source, contains("remote_player_slot_unavailable"));
      expect(source, contains('function createPublisherPeer(remotePeerId)'));
      expect(source, contains("message.type === 'peer-joined'"));
      expect(source, contains("message.type === 'peer-left'"));
      expect(source, contains('targetPeerId: remotePeerId'));
    },
  );

  test(
    'launch config gives every local player an independent keyboard map',
    () {
      final source = File('assets/emulator/index.html').readAsStringSync();

      expect(source, contains('function host4MultiplayerKeyboardConfig()'));
      for (final player in [1, 2, 3, 4]) {
        for (final button in [
          'up',
          'down',
          'left',
          'right',
          'a',
          'b',
          'x',
          'y',
          'l',
          'r',
          'select',
          'start',
        ]) {
          expect(source, contains('input_player${player}_$button'));
        }
      }
      expect(source, contains('...host4MultiplayerKeyboardConfig()'));
    },
  );

  test('player four uses non-numpad keys for synthetic keyboard input', () {
    final source = File('assets/emulator/index.html').readAsStringSync();

    expect(source, contains("input_player4_a: 'r'"));
    expect(source, isNot(contains("input_player4_a: 'num3'")));
  });

  test('FCEUmm multiplayer exposes its four-player adapter', () {
    final source = File('assets/emulator/index.html').readAsStringSync();

    expect(source, contains('function host4CoreInputConfig(coreName)'));
    expect(source, contains("if (coreName !== 'fceumm') return {};"));
    for (final player in [1, 2]) {
      expect(source, contains("input_libretro_device_p$player: '1'"));
    }
    for (final player in [3, 4]) {
      expect(source, contains("input_libretro_device_p$player: '257'"));
    }
    expect(source, contains("input_libretro_device_p5: '513'"));
    expect(source, contains('...host4CoreInputConfig(coreName)'));
  });

  test('dispatches every emulator input through the player-aware core API', () {
    final source = File('assets/emulator/index.html').readAsStringSync();

    expect(source, contains('var emulator = current.getEmulator();'));
    expect(source, contains('emulator.press(button, player'));
    expect(source, contains('emulator.pressDown(button, player)'));
    expect(source, contains('emulator.pressUp(button, player)'));
    expect(source, contains('inputConfig: inputConfig'));
    expect(source, contains('keyboardCode: keyboardCode'));
  });
}
