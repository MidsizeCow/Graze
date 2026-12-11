# Third-party notices

## The technique

Graze implements texel splatting as described in:

> Dylan Ebert, "Texel Splatting: Perspective-Stable 3D Pixel Art", 2026.
> [arXiv 2603.14587](https://arxiv.org/abs/2603.14587)

The paper's reference implementation is at
[github.com/dylanebert/texel-splatting](https://github.com/dylanebert/texel-splatting) (MIT).
Graze is a separate implementation for Godot: no code was copied from that repository.

The OKLab colour conversion in `addons/texel_renderer/shaders/posterize.gdshaderinc` uses Björn
Ottosson's published OKLab matrices ([bottosson.github.io/posts/oklab](https://bottosson.github.io/posts/oklab/)).

## Demo assets

The assets in `demo/assets/` and their licences are listed in [CREDITS.md](CREDITS.md).
The addon itself (`addons/texel_renderer/`) contains no third-party assets.
