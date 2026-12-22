using Test
using ZedPlotPane

# Ensure we don't open actual windows/browsers during testing
ENV["ZED_PLOT_PANE_TESTING"] = "true"

@testset "ZedPlotPane basics" begin
    # Helper to check if path contains expected components regardless of separators
    function contains_path_parts(full_path, parts...)
        normalized = replace(full_path, "\\" => "/")
        expected = join(parts, "/")
        return occursin(expected, normalized)
    end

    @test contains_path_parts(ZedPlotPane.plot_path(), ".cache", "zed-julia", "current-plot.png")
    @test contains_path_parts(ZedPlotPane.plot_path("svg"), ".cache", "zed-julia", "current-plot.svg")
    @test contains_path_parts(ZedPlotPane.plot_path("html"), ".cache", "zed-julia", "current-plot.html")
    @test contains_path_parts(ZedPlotPane.plot_path("jpg"), ".cache", "zed-julia", "current-plot.jpg")
    @test contains_path_parts(ZedPlotPane.plot_path("gif"), ".cache", "zed-julia", "current-plot.gif")

    d = ZedPlotPane.ZedDisplay()
    @test displayable(d, MIME("image/png"))
    @test displayable(d, MIME("image/jpeg"))
    @test displayable(d, MIME("image/gif"))
    @test displayable(d, MIME("text/html"))
    @test displayable(d, MIME("image/svg+xml"))
    @test !displayable(d, MIME("text/plain"))
end

@testset "auto-init controls" begin
    original = ZedPlotPane.auto_init_enabled()
    try
        ZedPlotPane.disable_auto_init!()
        @test !ZedPlotPane.auto_init_enabled()
        ZedPlotPane.enable_auto_init!()
        @test ZedPlotPane.auto_init_enabled()
    finally
        original ? ZedPlotPane.enable_auto_init!() : ZedPlotPane.disable_auto_init!()
    end
end

@testset "explicit public setup functions" begin
    displays = Base.Multimedia.displays
    before = count(d -> d isa ZedPlotPane.ZedDisplay, displays)
    try
        # Test split functions
        ZedPlotPane.setup_environment!()
        @test isfile(ZedPlotPane.plot_path("png"))
        @test isfile(ZedPlotPane.plot_path("svg"))
        @test isfile(ZedPlotPane.plot_path("html"))
        @test isfile(ZedPlotPane.plot_path("gif"))
        @test ENV["MPLBACKEND"] == "Agg"

        ZedPlotPane.register_display!()
        @test count(d -> d isa ZedPlotPane.ZedDisplay, displays) == before + (before == 0 ? 1 : 0)
    finally
        while count(d -> d isa ZedPlotPane.ZedDisplay, displays) > before
            idx = findfirst(d -> d isa ZedPlotPane.ZedDisplay, displays)
            idx === nothing && break
            splice!(displays, idx)
        end
    end
end

@testset "display registration is idempotent" begin
    displays = Base.Multimedia.displays
    before = count(d -> d isa ZedPlotPane.ZedDisplay, displays)
    try
        ZedPlotPane.setup_display!()
        after_first = count(d -> d isa ZedPlotPane.ZedDisplay, displays)
        ZedPlotPane.setup_display!()
        after_second = count(d -> d isa ZedPlotPane.ZedDisplay, displays)

        @test after_first == before + (before == 0 ? 1 : 0)
        @test after_second == after_first
        @test displays[end] isa ZedPlotPane.ZedDisplay
    finally
        while count(d -> d isa ZedPlotPane.ZedDisplay, displays) > before
            idx = findfirst(d -> d isa ZedPlotPane.ZedDisplay, displays)
            idx === nothing && break
            splice!(displays, idx)
        end
    end
end

# Define mock structs to test display outputs for various MIME types
struct MockPNG end
Base.showable(::MIME"image/png", ::MockPNG) = true
Base.show(io::IO, ::MIME"image/png", ::MockPNG) = write(io, "png-data")

struct MockSVG end
Base.showable(::MIME"image/svg+xml", ::MockSVG) = true
Base.show(io::IO, ::MIME"image/svg+xml", ::MockSVG) = write(io, "svg-data")

# Interactive plot: HTML containing JavaScript -> should open in the browser.
struct MockHTML end
Base.showable(::MIME"text/html", ::MockHTML) = true
Base.show(io::IO, ::MIME"text/html", ::MockHTML) = write(io, "<div><script>Plotly.newPlot()</script></div>")

# Static HTML (e.g. a pandas/polars/DataFrames table): pure markup, no JS ->
# must NOT open the browser and must fall through to text/plain.
struct MockTable end
Base.showable(::MIME"text/html", ::MockTable) = true
Base.show(io::IO, ::MIME"text/html", ::MockTable) = write(io, "<table><tr><td>1</td></tr></table>")

struct MockJPEG end
Base.showable(::MIME"image/jpeg", ::MockJPEG) = true
Base.show(io::IO, ::MIME"image/jpeg", ::MockJPEG) = write(io, "jpeg-data")

struct MockGIF end
Base.showable(::MIME"image/gif", ::MockGIF) = true
Base.show(io::IO, ::MIME"image/gif", ::MockGIF) = write(io, "gif-data")

@testset "display support for multiple MIME types" begin
    # Ensure display works for MockPNG
    d = ZedPlotPane.ZedDisplay()

    display(d, MockPNG())
    @test read(ZedPlotPane.plot_path("png"), String) == "png-data"

    display(d, MockSVG())
    @test read(ZedPlotPane.plot_path("svg"), String) == "svg-data"

    display(d, MockHTML())
    @test read(ZedPlotPane.plot_path("html"), String) == "<div><script>Plotly.newPlot()</script></div>"

    display(d, MockJPEG())
    @test read(ZedPlotPane.plot_path("jpg"), String) == "jpeg-data"

    display(d, MockGIF())
    @test read(ZedPlotPane.plot_path("gif"), String) == "gif-data"
end

@testset "interactive HTML detection" begin
    @test ZedPlotPane._is_interactive_html("<div><script>x()</script></div>")
    @test ZedPlotPane._is_interactive_html("<iframe srcdoc=\"...\"></iframe>")
    @test ZedPlotPane._is_interactive_html("<SCRIPT>x()</SCRIPT>")  # case-insensitive
    @test !ZedPlotPane._is_interactive_html("<table><tr><td>1</td></tr></table>")
    @test !ZedPlotPane._is_interactive_html("<div><style>.a{}</style><table></table></div>")
end

@testset "static HTML tables do not open a browser" begin
    d = ZedPlotPane.ZedDisplay()
    # Seed the cache file with a sentinel so we can detect an unwanted overwrite.
    sentinel = "SENTINEL-DO-NOT-OVERWRITE"
    write(ZedPlotPane.plot_path("html"), sentinel)

    # MockTable is only showable as text/html and contains no JS, so ZedDisplay
    # must decline it (MethodError) -> the REPL falls back to text/plain.
    @test_throws MethodError display(d, MockTable())
    # The cache file must be untouched (no spurious HTML write).
    @test read(ZedPlotPane.plot_path("html"), String) == sentinel
end

@testset "open_pane" begin
    # Should not throw even if 'zed' is missing
    @test_nowarn open_pane()
    @test_nowarn open_pane("svg")
    @test ZedPlotPane._LAST_OPENED_PATH[] == ZedPlotPane.plot_path("svg")
    # Without args, reopens last opened path
    @test_nowarn open_pane()
    @test ZedPlotPane._LAST_OPENED_PATH[] == ZedPlotPane.plot_path("svg")
    # Reset back to png
    @test_nowarn open_pane("png")
    @test ZedPlotPane._LAST_OPENED_PATH[] == ZedPlotPane.plot_path("png")
end

@testset "OS-specific Zed CLI fallback paths" begin
    mac_paths = ZedPlotPane._zed_cli_fallback_paths(; isapple=true, iswindows=false, islinux=false, home="/Users/tester")
    @test "/Applications/Zed.app/Contents/MacOS/cli" in mac_paths
    @test any(p -> endswith(replace(p, "\\" => "/"), "/Users/tester/Applications/Zed.app/Contents/MacOS/cli"), mac_paths)

    win_env = Dict("LOCALAPPDATA" => "C:\\Users\\tester\\AppData\\Local")
    win_paths = ZedPlotPane._zed_cli_fallback_paths(; isapple=false, iswindows=true, islinux=false, env=win_env)
    @test any(p -> occursin("Programs", p) && endswith(p, "zed.exe"), win_paths)
    @test any(p -> occursin("Zed Preview", p), win_paths)
    @test isempty(ZedPlotPane._zed_cli_fallback_paths(; isapple=false, iswindows=true, islinux=false, env=Dict{String,String}()))

    linux_paths = ZedPlotPane._zed_cli_fallback_paths(; isapple=false, iswindows=false, islinux=true, home="/home/tester")
    @test any(p -> endswith(replace(p, "\\" => "/"), "/home/tester/.local/bin/zed"), linux_paths)
    @test "/usr/local/bin/zed" in linux_paths
    @test "/var/lib/flatpak/exports/bin/dev.zed.Zed" in linux_paths
end

struct MockIndexedPNG
    label::String
end
Base.showable(::MIME"image/png", ::MockIndexedPNG) = true
Base.show(io::IO, ::MIME"image/png", x::MockIndexedPNG) = write(io, x.label)

struct MockDualPNGSVG end
Base.showable(::MIME"image/png", ::MockDualPNGSVG) = true
Base.show(io::IO, ::MIME"image/png", ::MockDualPNGSVG) = write(io, "dual-png")
Base.showable(::MIME"image/svg+xml", ::MockDualPNGSVG) = true
Base.show(io::IO, ::MIME"image/svg+xml", ::MockDualPNGSVG) = write(io, "<svg>dual-svg</svg>")

@testset "plot history navigation and limits" begin
    d = ZedPlotPane.ZedDisplay()
    orig_limit = history_limit()
    try
        clear_history!()
        @test isempty(plot_history())
        @test history_index() == 0
        @test prev_plot() == false
        @test next_plot() == false
        @test show_plot(1) == false

        display(d, MockIndexedPNG("plot-1"))
        display(d, MockIndexedPNG("plot-2"))
        display(d, MockIndexedPNG("plot-3"))

        @test length(plot_history()) == 3
        @test history_index() == 3
        @test read(ZedPlotPane.plot_path("png"), String) == "plot-3"
        @test next_plot() == false

        @test prev_plot() == true
        @test history_index() == 2
        @test read(ZedPlotPane.plot_path("png"), String) == "plot-2"

        @test prev_plot() == true
        @test history_index() == 1
        @test read(ZedPlotPane.plot_path("png"), String) == "plot-1"
        @test prev_plot() == false

        @test next_plot(2) == true
        @test history_index() == 3
        @test read(ZedPlotPane.plot_path("png"), String) == "plot-3"

        @test show_plot(2) == true
        @test history_index() == 2
        @test read(ZedPlotPane.plot_path("png"), String) == "plot-2"
        @test_throws BoundsError show_plot(0)
        @test_throws BoundsError show_plot(4)
        @test_throws ArgumentError prev_plot(0)
        @test_throws ArgumentError next_plot(0)

        # Displaying a new plot while stepped back truncates forward history
        display(d, MockIndexedPNG("plot-2b"))
        @test length(plot_history()) == 3
        @test history_index() == 3
        @test String(plot_history()[3].data) == "plot-2b"

        # History limit trims oldest entries
        set_history_limit!(2)
        @test history_limit() == 2
        @test length(plot_history()) == 2
        @test history_index() == 2
        @test String(plot_history()[1].data) == "plot-2"
        @test String(plot_history()[2].data) == "plot-2b"

        display(d, MockIndexedPNG("plot-4"))
        @test length(plot_history()) == 2
        @test String(plot_history()[1].data) == "plot-2b"
        @test String(plot_history()[2].data) == "plot-4"

        # Setting limit to 0 disables recording and clears history
        set_history_limit!(0)
        @test isempty(plot_history())
        @test history_index() == 0
        display(d, MockIndexedPNG("unrecorded"))
        @test isempty(plot_history())

        @test_throws ArgumentError set_history_limit!(-1)
    finally
        set_history_limit!(orig_limit)
        clear_history!()
    end
end

@testset "SVG display mode" begin
    d = ZedPlotPane.ZedDisplay()
    orig_mode = svg_mode()
    try
        @test svg_mode() === :browser
        @test_throws ArgumentError set_svg_mode!(:invalid)

        # In :zed mode, SVG is written to current-plot.svg and html cache is untouched
        set_svg_mode!(:zed)
        @test svg_mode() === :zed
        sentinel = "HTML-SENTINEL-SVG-ZED-MODE"
        write(ZedPlotPane.plot_path("html"), sentinel)
        ZedPlotPane._LAST_OPENED_PATH[] = ""

        display(d, MockSVG())
        @test read(ZedPlotPane.plot_path("svg"), String) == "svg-data"
        @test read(ZedPlotPane.plot_path("html"), String) == sentinel
        @test ZedPlotPane._LAST_OPENED_PATH[] == ZedPlotPane.plot_path("svg")

        # In :browser mode, SVG is wrapped into current-plot.html
        set_svg_mode!(:browser)
        display(d, MockSVG())
        @test occursin("svg-data", read(ZedPlotPane.plot_path("html"), String))
    finally
        set_svg_mode!(orig_mode)
    end
end

@testset "MIME priority customization" begin
    d = ZedPlotPane.ZedDisplay()
    orig_mode = svg_mode()
    try
        # Default prefers PNG over SVG
        reset_mime_priority!()
        @test first(mime_priority()) == MIME("image/png")
        display(d, MockDualPNGSVG())
        @test read(ZedPlotPane.plot_path("png"), String) == "dual-png"

        # Prioritize SVG over PNG
        set_mime_priority!(["image/svg+xml", "image/png"])
        @test mime_priority() == [MIME("image/svg+xml"), MIME("image/png")]
        @test displayable(d, MIME("image/svg+xml"))
        @test displayable(d, MIME("image/png"))
        @test !displayable(d, MIME("text/html"))

        set_svg_mode!(:zed)
        display(d, MockDualPNGSVG())
        @test read(ZedPlotPane.plot_path("svg"), String) == "<svg>dual-svg</svg>"

        @test_throws ArgumentError set_mime_priority!(String[])
        @test_throws ArgumentError set_mime_priority!(["application/pdf"])
    finally
        set_svg_mode!(orig_mode)
        reset_mime_priority!()
    end
end

# Integration tests against real plotting/data libraries (optional deps inside).
include("integration.jl")
