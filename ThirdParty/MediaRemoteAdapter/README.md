# MediaRemoteAdapter

This directory contains `Sources/CIMediaRemote`, `Sources/MediaRemoteAdapter/Resources/run.pl` and the [BSD license](MediaRemoteAdapter-LICENSE.txt) from [ejbills/mediaremote-adapter at 7d5b6cc](https://github.com/ejbills/mediaremote-adapter/tree/7d5b6cc99b933ae2a2378d11ee9798acf6b69009), a fork of [ungive/mediaremote-adapter](https://github.com/ungive/mediaremote-adapter). Xcode builds it locally without a download step.

Xcode builds and embeds the framework without linking it into OwlGlass. Only the dashboard's automatic player uses the helper, in a separate process. It depends on system Perl and the private MediaRemote framework. It can stop working after a macOS update. Direct Music and Spotify automation and media keys are independent.

When updating, copy the same upstream files, update the revision and license here, and retain these local changes.

- Use explicit `(void)` prototypes in MediaRemote.h and MediaRemote.m for Clang.
- Exit the run loop at EOF on the command pipe in MediaRemoteAdapter.m. This replaces the upstream five-second parent process poll.
- Deliver playback notifications on the adapter's serial queue so simultaneous updates cannot race when replacing the pending work. Emit `NIL` when a session loses its title to clear stale playback controls.
- Accept the `refresh` command to return a fresh snapshot when a player does not report a seek or play/pause change. Discard callbacks from superseded requests.

Test the stream format, controls, shutdown and missing-helper fallback.
