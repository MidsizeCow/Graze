# Graze

```text
                                       /;    ;\
                                   __  \\____//
                                  /{_\_/   `'\____
                                  \___   (o)  (o  }
       _____________________________/          :--'
   ,-,'`@@@@@@@@       @@@@@@         \_    `__\
  ;:(  @@@@@@@@@        @@@             \___(o'o)
  :: )  @@@@          @@@@@@        ,'@@(  `===='
  :: : @@@@@:          @@@@         `@@@:
  :: \  @@@@@:       @@@@@@@)    (  '@@@'
  ;; /\      /`,    @@@@@@@@@\   :@@@@@)
  ::/  )    {_----------------:  :~`,~~;
 ;;'`; :   )                  :  / `; ;
;;;; : :   ;                  :  ;  ; :
`'`' / :  :                   :  :  : :
    )_ \__;      ";"          :_ ;  \_\       `,','
    :__\  \    * `,'*         \  \  :  \   *  8`;'*  *
        `^'     \ :/           `^'  `-^-'   \v/ :  \/
                                                                  ASCII by Bill Ames
```

*Lazy visuals for a lazy cow. Graze on pixel art you didn't have to draw.*

**Stable 3D pixel art for Godot 4.7.** Graze draws your game's static world with *texel splatting*
([Ebert 2026](https://arxiv.org/abs/2603.14587)). The world is captured into low-res cube probes
locked to a world grid, then redrawn as small world-space squares. Because the pixels belong to the
world, not the screen, they don't crawl or shimmer when the camera moves or turns. Characters and
anything else that moves are pixelated live and drawn over the world with correct depth.

Built with AI agent tooling (Claude Code), directed and debugged by me: see the [case study](docs/case-study.md).

![Graze running in Sponza](docs/images/sponza-main-hall.png)

## Docs

- **[Design doc](docs/design.md)**: a one-page overview of how Graze works, its rules and its costs.
- **[Case study](docs/case-study.md)**: how it was built and debugged, bug by bug, with measurements.

## Quick setup

Requires Godot 4.7 with the Forward+ renderer.

1. Copy `addons/texel_renderer/` into your project at the same path.
2. Open **Project > Project Settings > Plugins** and enable **Graze**.
3. Add a **TexelRenderer** node directly under the root of each 3D level that should get the look.
4. Run the game. Remove the node and the level renders as before.

Anything that moves is found automatically. For the rest (things moved by an AnimationPlayer,
effects that animate in place), add them to the group `texel_dynamic`. Visual layers 21-32 are
reserved for the renderer. Tuning, props, moving lights and the in-game tools are covered in the
[addon README](addons/texel_renderer/README.md).

## Try the demo

Clone this repo and open it in Godot 4.7, then press **F5** for a moonlit courtyard with a fly camera.

| Key | What it does |
| --- | --- |
| WASD + mouse | Fly (Shift fast, Q/E down/up) |
| T | Toggle a torch in hand (a moving light) |
| F1 | Tuning panel (also swaps in the test rooms) |
| F6 | Debug views, e.g. which probe drew each pixel |
| F7 | Snapshot dump for bug reports |

## Tests

`bash tests/run_all.sh` runs the headless checks, a probe sweep, a look comparison against
committed screenshots and a smoke run of the demo. It prints `ALL PASS` or what failed. Set `GODOT`
to your Godot 4.7 console executable if `godot` isn't on your PATH.

## Contributing, license and credits

- Bug reports and PRs: see [CONTRIBUTING.md](CONTRIBUTING.md).
- License: [MIT](LICENSE).
- Technique: Dylan Ebert, *Texel Splatting* (arXiv 2603.14587). See
  [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
- Demo assets (Quaternius, KayKit, Poly Haven, all CC0): [CREDITS.md](CREDITS.md).
