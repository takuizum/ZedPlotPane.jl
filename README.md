# ZedPlotPane.jl

Julia-side runtime for plot-pane integration in the [Zed editor](https://zed.dev).
Renders plots from `Plots.jl`, `Makie.jl`, `Images.jl`, and any library with
`image/png`, `image/svg+xml`, `image/jpeg`, or `text/html` MIME support into a persistent side pane in Zed (or your system web browser for dynamic plots) — no Jupyter, no IJulia, no separate GUI window.

![ZedPlotPane in action](https://github.com/user-attachments/assets/3681b379-cf0d-4157-8acc-be2aa0290b77)

## How it works

A custom `ZedDisplay <: AbstractDisplay` is registered via `pushdisplay()`. Every
plot overwrites a format-specific cache file (`~/.cache/zed-julia/current-plot.<ext>` where `<ext>` is `png`, `svg`, `jpg`, or `html`).

- **Static plots (PNG, SVG, JPEG)**: Opened in Zed's viewer. When the file changes, Zed's editor detects the change via its built-in `fs::watch()` and reloads the pane in ~100 ms — no CLI invocation, no focus change.
- **Dynamic/Interactive plots (HTML)**: Opened automatically in your system's default web browser (as Zed does not natively support webviews).

Use it together with the [`zed-julia`](https://github.com/JuliaEditorSupport/zed-julia)
extension.


## Installation

### Install from the official registry (General)

```julia
using Pkg
Pkg.add("ZedPlotPane")
```

### Install the development version from GitHub

```julia
using Pkg
Pkg.add(url = "https://github.com/takuizum/ZedPlotPane.jl")
```

For reproducibility, pin to a tag or commit:

```julia
Pkg.add(url = "https://github.com/takuizum/ZedPlotPane.jl", rev = "v0.1.0")
# or: rev = "<commit-sha>"
```

## Basic usage

```julia
using ZedPlotPane

ZedPlotPane.setup_display!()
println(ZedPlotPane.plot_path())
```

## Plots.jl example

```julia
using ZedPlotPane
using Plots

ZedPlotPane.setup_display!()
plot(1:10, rand(10), title = "Plots.jl in Zed")
```

## Makie.jl example

```julia
using ZedPlotPane
using CairoMakie

ZedPlotPane.setup_display!()
f = Figure()
Axis(f[1, 1])
lines!(1:10, rand(10))
display(f)
```

## Matplotlib / PythonCall example

```julia
using ZedPlotPane
using PythonCall

ZedPlotPane.setup_display!()
plt = pyimport("matplotlib.pyplot")
plt.plot(1:10, rand(10))
display(plt.gcf())
```

> **Note**: For Matplotlib, `ZedPlotPane` automatically sets `ENV["MPLBACKEND"] = "Agg"` to capture plots. If you use `PythonCall.jl` or `PyCall.jl`, make sure to call `display(plt.gcf())` to send the current figure to the Zed Plot Pane.
>
> If your environment cannot download Python via Conda (for example, due to a firewall), set `JULIA_PYTHONCALL_EXE` to a system Python (for example, `python` or `python3`) before starting Julia.

## Auto-init behavior

Auto-init is enabled by default in interactive Julia sessions.

```julia
ZedPlotPane.auto_init_enabled()
ZedPlotPane.disable_auto_init!()
ZedPlotPane.enable_auto_init!()
```

## Redisplaying the plot pane

If you close the plot pane in Zed, you can reopen it manually without waiting for the next plot:

```julia
using ZedPlotPane
open_pane()        # reopens the most recently displayed format (default: png)
open_pane("svg")   # or specify a format explicitly
```

## Plot history

`ZedPlotPane` keeps an in-memory history of displayed plots (default: last 50 plots) so you can step backward and forward without re-running code:

![Plot history in Zed](assets/plot_history_demo.gif)

```julia
prev_plot()         # step back 1 plot (or prev_plot(n))
next_plot()         # step forward 1 plot (or next_plot(n))
show_plot(2)        # jump directly to entry #2
plot_history()      # inspect recorded PlotEntry list
history_index()     # current 1-based position
clear_history!()    # clear history
set_history_limit!(100) # change max entries (0 disables recording)
```

## SVG display mode & MIME priority

By default, `image/svg+xml` plots are wrapped in HTML and opened in your system web browser. If you prefer Zed's native SVG preview (`svg: open preview`), switch to `:zed` mode:

![SVG mode in Zed](assets/svg_zed_mode.png)

```julia
set_svg_mode!(:zed)      # open current-plot.svg in Zed
set_svg_mode!(:browser)  # default: open via HTML wrapper in browser
svg_mode()               # check current mode
```

You can also customize the MIME priority order (default: PNG → JPEG → GIF → HTML → SVG):

```julia
set_mime_priority!(["image/svg+xml", "image/png", "text/html"])
mime_priority()
reset_mime_priority!()
```

## Notes

- If the `zed` command is not available in your `PATH`, the package automatically searches OS-specific default installation locations on **macOS** (`/Applications/Zed.app/Contents/MacOS/cli`, `~/Applications/Zed.app/...`, fallback `open -a Zed`), **Windows** (`%LOCALAPPDATA%\Programs\Zed\bin\zed.exe` etc.), and **Linux** (`~/.local/bin/zed`, `/usr/local/bin/zed`, Flatpak exports, etc.).
- You can override or specify a custom Zed CLI path by setting the `ZED_CLI_PATH` environment variable.
- Zed extension-specific task/config files stay in `zed-julia`, not in this package.
