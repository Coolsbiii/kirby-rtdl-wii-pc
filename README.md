# Kirby's Return to Dream Land — native Windows / Linux port (Wii, RTFE01)

Kirby's Return to Dream Land (USA, Nintendo Wii, 2011) rebuilt as a native program on the wii-recomp stack:
the console's PowerPC code is translated to C in CI and compiled, the runtime replaces the hardware, and the
game draws through Vulkan.

The USA disc (SUKE01) comes from the URL pinned in `game.json` (SHA-1 checked). Nothing from the game is in
this repository: the disc is fetched, translated and packed in CI.

## Play (Windows)

1. Download the newest `kirby-rtdl-wii-pc-windows.zip` from the `latest` release.
2. Unzip it with 7-Zip (LZMA zip) and open `play\Play.bat`.
3. `Play.bat` (or `launch.ps1`) sets picture size, full screen, sound and each remote's controller attachment;
   the choices are saved beside the build. Controls live in `play\controllers.ini`.

## Build from source

    bash scripts/setup-linux.sh --fetch     # Linux: fetches the disc, builds play/
    ./scripts/setup-windows.ps1 -Fetch      # Windows (MSYS2 CLANG64)

CI: `.github/workflows/build.yml` builds both, runs the headless play test on lavapipe and publishes the
Windows zip and the play-test screenshots.
