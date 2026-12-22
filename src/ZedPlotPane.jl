module ZedPlotPane

export ZedDisplay,
    PlotEntry,
    auto_init_enabled,
    disable_auto_init!,
    enable_auto_init!,
    plot_path,
    setup_display!,
    register_display!,
    setup_environment!,
    open_pane,
    prev_plot,
    next_plot,
    show_plot,
    plot_history,
    history_index,
    clear_history!,
    history_limit,
    set_history_limit!,
    svg_mode,
    set_svg_mode!,
    mime_priority,
    set_mime_priority!,
    reset_mime_priority!

const CACHE_DIR = expanduser("~/.cache/zed-julia")

const SUPPORTED_MIMES = (
    MIME("image/png"),
    MIME("image/jpeg"),
    MIME("image/gif"),
    MIME("text/html"),
    MIME("image/svg+xml"),
)

const DEFAULT_MIME_PRIORITY = SUPPORTED_MIMES

const BLANK_PNG = UInt8[
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
    0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
    0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x62, 0x00, 0x01, 0x00, 0x00,
    0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
    0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]

const BLANK_SVG = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1\" height=\"1\"></svg>"

const BLANK_HTML = "<!DOCTYPE html><html><head><meta charset=\"utf-8\"></head><body></body></html>"

const BLANK_GIF = UInt8[
    0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 0x01, 0x00, 0x01, 0x00, 0x80, 0x00,
    0x00, 0x00, 0x00, 0x00, 0xff, 0xff, 0xff, 0x21, 0xf9, 0x04, 0x01, 0x00,
    0x00, 0x00, 0x00, 0x2c, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00,
    0x00, 0x02, 0x02, 0x44, 0x01, 0x00, 0x3b
]

struct ZedDisplay <: AbstractDisplay end

"""
    PlotEntry

A recorded plot in the display history, holding its MIME type, file extension,
and raw serialized bytes.
"""
struct PlotEntry
    mime::MIME
    ext::String
    data::Vector{UInt8}
end

const _LAST_OPENED_PATH = Ref{String}("")
const _AUTO_INIT = Ref(true)
const _CALLBACK_REGISTERED = Ref(false)
const _SVG_MODE = Ref{Symbol}(:browser)
const _MIME_PRIORITY = Ref{Vector{MIME}}(MIME[m for m in DEFAULT_MIME_PRIORITY])

const _PLOT_HISTORY = PlotEntry[]
const _HISTORY_INDEX = Ref{Int}(0)
const _HISTORY_LIMIT = Ref{Int}(50)

Base.displayable(::ZedDisplay, mime::MIME) = any(m -> m == mime, _MIME_PRIORITY[])

plot_path() = joinpath(CACHE_DIR, "current-plot.png")
plot_path(ext::AbstractString) = joinpath(CACHE_DIR, "current-plot.$ext")

auto_init_enabled() = _AUTO_INIT[]
enable_auto_init!() = (_AUTO_INIT[] = true)
disable_auto_init!() = (_AUTO_INIT[] = false)

"""
    svg_mode() -> Symbol

Return the current SVG display mode: `:browser` (default, wraps SVG in HTML and
opens in the system web browser) or `:zed` (opens `current-plot.svg` directly in
Zed for use with Zed's native SVG preview).
"""
svg_mode() = _SVG_MODE[]

"""
    set_svg_mode!(mode::Symbol)

Set how `image/svg+xml` plots are displayed. Valid modes are `:browser` and `:zed`.
"""
function set_svg_mode!(mode::Symbol)
    if mode !== :browser && mode !== :zed
        throw(ArgumentError("Invalid svg_mode: $(repr(mode)). Expected :browser or :zed."))
    end
    _SVG_MODE[] = mode
    return mode
end

"""
    mime_priority() -> Vector{MIME}

Return the current MIME type priority order used by `ZedDisplay`.
"""
mime_priority() = copy(_MIME_PRIORITY[])

"""
    set_mime_priority!(mimes)

Set the MIME type priority order used by `ZedDisplay`. Accepts an iterable of
`MIME` values or MIME strings (e.g. `["image/svg+xml", "image/png"]`).
"""
function set_mime_priority!(mimes)
    parsed = MIME[]
    for m in mimes
        mime = m isa MIME ? m : MIME(String(m))
        if !any(s -> s == mime, SUPPORTED_MIMES)
            supported_str = join(string.(SUPPORTED_MIMES), ", ")
            throw(ArgumentError("Unsupported MIME type: $(string(mime)). Supported: $(supported_str)"))
        end
        any(existing -> existing == mime, parsed) || push!(parsed, mime)
    end
    isempty(parsed) && throw(ArgumentError("MIME priority list cannot be empty."))
    _MIME_PRIORITY[] = parsed
    return copy(parsed)
end

"""
    reset_mime_priority!()

Reset the MIME type priority order to the default.
"""
function reset_mime_priority!()
    _MIME_PRIORITY[] = MIME[m for m in DEFAULT_MIME_PRIORITY]
    return mime_priority()
end

"""
    plot_history() -> Vector{PlotEntry}

Return a copy of the recorded plot history (including defensive copies of each
entry's byte buffer).
"""
plot_history() = PlotEntry[PlotEntry(e.mime, e.ext, copy(e.data)) for e in _PLOT_HISTORY]

"""
    history_index() -> Int

Return the 1-based index of the currently active plot in history (`0` if empty).
"""
history_index() = _HISTORY_INDEX[]

"""
    history_limit() -> Int

Return the maximum number of plots retained in history (`0` disables recording).
"""
history_limit() = _HISTORY_LIMIT[]

"""
    set_history_limit!(n::Integer)

Set the maximum number of plots retained in history. Setting `0` disables
recording and clears existing history.
"""
function set_history_limit!(n::Integer)
    n < 0 && throw(ArgumentError("History limit must be non-negative, got $n."))
    limit = Int(n)
    _HISTORY_LIMIT[] = limit
    if limit == 0
        empty!(_PLOT_HISTORY)
        _HISTORY_INDEX[] = 0
    elseif length(_PLOT_HISTORY) > limit
        drop = length(_PLOT_HISTORY) - limit
        deleteat!(_PLOT_HISTORY, 1:drop)
        _HISTORY_INDEX[] = max(1, _HISTORY_INDEX[] - drop)
    end
    return limit
end

"""
    clear_history!()

Clear all recorded plots from history.
"""
function clear_history!()
    empty!(_PLOT_HISTORY)
    _HISTORY_INDEX[] = 0
    return nothing
end

function _record_history!(entry::PlotEntry)
    limit = _HISTORY_LIMIT[]
    limit <= 0 && return
    if _HISTORY_INDEX[] < length(_PLOT_HISTORY)
        resize!(_PLOT_HISTORY, _HISTORY_INDEX[])
    end
    push!(_PLOT_HISTORY, entry)
    while length(_PLOT_HISTORY) > limit
        popfirst!(_PLOT_HISTORY)
    end
    _HISTORY_INDEX[] = length(_PLOT_HISTORY)
    return nothing
end

function _ensure_plot_files()
    isdir(CACHE_DIR) || mkpath(CACHE_DIR)
    isfile(plot_path("png")) || write(plot_path("png"), BLANK_PNG)
    isfile(plot_path("svg")) || write(plot_path("svg"), BLANK_SVG)
    isfile(plot_path("html")) || write(plot_path("html"), BLANK_HTML)
    isfile(plot_path("gif")) || write(plot_path("gif"), BLANK_GIF)
end

function _write_image(path, x, mime::MIME)
    if hasfield(typeof(x), :filename)
        try
            if abspath(x.filename) == abspath(path)
                return
            end
        catch
        end
    end
    open(path, "w") do io
        Base.invokelatest(show, io, mime, x)
    end
end

"""
    _zed_cli_fallback_paths(; isapple, iswindows, islinux, env, home) -> Vector{String}

Return OS-specific candidate paths for the Zed CLI executable when `zed` is not
found on `PATH`.
"""
function _zed_cli_fallback_paths(;
    isapple::Bool = Sys.isapple(),
    iswindows::Bool = Sys.iswindows(),
    islinux::Bool = Sys.islinux(),
    env = ENV,
    home::AbstractString = homedir(),
)
    paths = String[]
    if isapple
        push!(paths, "/Applications/Zed.app/Contents/MacOS/cli")
        push!(paths, joinpath(home, "Applications", "Zed.app", "Contents", "MacOS", "cli"))
    elseif iswindows
        localappdata = get(env, "LOCALAPPDATA", "")
        if !isempty(localappdata)
            push!(paths, joinpath(localappdata, "Programs", "Zed", "bin", "zed.exe"))
            push!(paths, joinpath(localappdata, "Programs", "Zed", "Zed.exe"))
            push!(paths, joinpath(localappdata, "Programs", "Zed Preview", "bin", "zed.exe"))
            push!(paths, joinpath(localappdata, "Zed", "zed.exe"))
        end
    elseif islinux
        push!(paths, joinpath(home, ".local", "bin", "zed"))
        push!(paths, joinpath(home, ".local", "zed.app", "bin", "zed"))
        push!(paths, "/usr/local/bin/zed")
        push!(paths, "/usr/bin/zed")
        push!(paths, joinpath(home, ".local", "share", "flatpak", "exports", "bin", "dev.zed.Zed"))
        push!(paths, "/var/lib/flatpak/exports/bin/dev.zed.Zed")
    end
    return paths
end

function _open_viewer(path)
    get(ENV, "ZED_PLOT_PANE_TESTING", "false") == "true" && return true

    # 1. Custom ENV path
    cmd = get(ENV, "ZED_CLI_PATH", "")
    if !isempty(cmd)
        try
            run(Cmd([cmd, path]); wait=false)
            return true
        catch
        end
    end

    # 2. System PATH lookup
    cmd = Sys.which("zed")
    if cmd === nothing && Sys.iswindows()
        cmd = Sys.which("zed.exe")
    end
    if cmd !== nothing
        try
            run(Cmd([cmd, path]); wait=false)
            return true
        catch
        end
    end

    # 3. OS-specific fallback CLI paths (macOS, Windows, Linux)
    for candidate in _zed_cli_fallback_paths()
        if isfile(candidate)
            try
                run(Cmd([candidate, path]); wait=false)
                return true
            catch
            end
        end
    end

    # 4. macOS app-launch fallback
    if Sys.isapple()
        try
            run(Cmd(["open", "-a", "Zed", path]); wait=false)
            return true
        catch
        end
    end

    return false
end

function _open_viewer()
    _open_viewer(plot_path("png"))
end

function _open_in_browser(path)
    get(ENV, "ZED_PLOT_PANE_TESTING", "false") == "true" && return true

    if Sys.isapple()
        try
            run(Cmd(["open", path]); wait=false)
            return true
        catch
        end
    elseif Sys.iswindows()
        try
            run(Cmd(["cmd", "/c", "start", "", path]); wait=false)
            return true
        catch
        end
    elseif Sys.islinux()
        try
            run(Cmd(["xdg-open", path]); wait=false)
            return true
        catch
        end
    end
    return false
end

function mime_to_ext(mime::MIME)
    mstr = string(mime)
    if mstr == "text/html"
        return "html"
    elseif mstr == "image/svg+xml"
        return "svg"
    elseif mstr == "image/png"
        return "png"
    elseif mstr == "image/jpeg"
        return "jpg"
    elseif mstr == "image/gif"
        return "gif"
    else
        return "png"
    end
end

"""
    _is_interactive_html(html) -> Bool

Heuristic to decide whether a `text/html` representation is an interactive web
plot (Plotly, Bokeh, VegaLite/Altair, WGLMakie, folium, ...) that should be
opened in the browser, versus static markup such as a `pandas`/`polars`/
`DataFrames` table, `Base.Docs.HTML`, or rendered Markdown that should fall
through to the REPL's `text/plain` rendering.

Interactive plots embed JavaScript (`<script>`) or wrap their content in an
`<iframe>` (e.g. folium escapes its `<script>` inside an iframe `srcdoc`),
whereas static tables are pure markup. Keying on those two markers cleanly
separates the two without enumerating every plotting library.
"""
_is_interactive_html(html::AbstractString) = occursin(r"<script|<iframe"i, html)

function _svg_html_wrapper(svg_content::AbstractString)
    return """
    <!DOCTYPE html>
    <html>
    <head>
        <meta charset="utf-8">
        <title>Zed Plot SVG Preview</title>
        <style>
            body {
                margin: 0;
                display: flex;
                justify-content: center;
                align-items: center;
                height: 100vh;
                background-color: #1e1e24;
            }
            svg {
                max-width: 95vw;
                max-height: 95vh;
            }
        </style>
    </head>
    <body>
        $(svg_content)
    </body>
    </html>
    """
end

function _present_file(mime::MIME, path::AbstractString; history_label::Union{Nothing,String}=nothing)
    suffix = history_label === nothing ? "" : " $(history_label)"
    if mime == MIME("text/html")
        _open_in_browser(path)
        printstyled("[Zed] dynamic plot opened in browser$(suffix): $(path)\n"; color=:cyan)
        return
    end

    if mime == MIME("image/svg+xml") && _SVG_MODE[] === :browser
        svg_content = read(path, String)
        html_path = plot_path("html")
        write(html_path, _svg_html_wrapper(svg_content))
        _open_in_browser(html_path)
        printstyled("[Zed] SVG plot opened in browser via HTML wrapper$(suffix): $(html_path)\n"; color=:cyan)
        return
    end

    if path != _LAST_OPENED_PATH[]
        _LAST_OPENED_PATH[] = path
        if _open_viewer(path)
            if mime == MIME("image/svg+xml")
                printstyled("[Zed] SVG plot opened in Zed$(suffix) — run \"svg: open preview\" to view rendered SVG\n"; color=:cyan)
            else
                printstyled("[Zed] plot pane opened$(suffix) - drag tab to a split for persistent side pane\n"; color=:cyan)
            end
        else
            printstyled("[Zed] plot saved to $(path)$(suffix)\n"; color=:yellow)
        end
    else
        printstyled("[Zed] plot updated$(suffix)\n"; color=:cyan)
    end
end

function _restore_history_index!(idx::Int)
    _ensure_plot_files()
    _HISTORY_INDEX[] = idx
    entry = _PLOT_HISTORY[idx]
    path = plot_path(entry.ext)
    write(path, entry.data)
    _present_file(entry.mime, path; history_label="($(idx)/$(length(_PLOT_HISTORY)))")
    return true
end

"""
    prev_plot(n::Integer=1) -> Bool

Step backward `n` plots in history and re-display that plot in Zed (or the
browser for dynamic plots). Returns `false` if history is empty or already at
the oldest entry.
"""
function prev_plot(n::Integer=1)
    n < 1 && throw(ArgumentError("Step must be >= 1, got $n."))
    if isempty(_PLOT_HISTORY)
        printstyled("[Zed] plot history is empty\n"; color=:yellow)
        return false
    end
    if _HISTORY_INDEX[] <= 1
        printstyled("[Zed] already at oldest plot (1/$(length(_PLOT_HISTORY)))\n"; color=:yellow)
        return false
    end
    target = max(1, _HISTORY_INDEX[] - Int(n))
    return _restore_history_index!(target)
end

"""
    next_plot(n::Integer=1) -> Bool

Step forward `n` plots in history and re-display that plot in Zed (or the
browser for dynamic plots). Returns `false` if history is empty or already at
the newest entry.
"""
function next_plot(n::Integer=1)
    n < 1 && throw(ArgumentError("Step must be >= 1, got $n."))
    if isempty(_PLOT_HISTORY)
        printstyled("[Zed] plot history is empty\n"; color=:yellow)
        return false
    end
    if _HISTORY_INDEX[] >= length(_PLOT_HISTORY)
        printstyled("[Zed] already at newest plot ($(length(_PLOT_HISTORY))/$(length(_PLOT_HISTORY)))\n"; color=:yellow)
        return false
    end
    target = min(length(_PLOT_HISTORY), _HISTORY_INDEX[] + Int(n))
    return _restore_history_index!(target)
end

"""
    show_plot(index::Integer) -> Bool

Jump directly to the 1-based `index` in plot history and re-display it.
"""
function show_plot(index::Integer)
    if isempty(_PLOT_HISTORY)
        printstyled("[Zed] plot history is empty\n"; color=:yellow)
        return false
    end
    idx = Int(index)
    if idx < 1 || idx > length(_PLOT_HISTORY)
        throw(BoundsError(_PLOT_HISTORY, idx))
    end
    return _restore_history_index!(idx)
end

function Base.display(::ZedDisplay, x)
    _ensure_plot_files()
    for mime in _MIME_PRIORITY[]
        Base.invokelatest(showable, mime, x) || continue

        # text/html is ambiguous: interactive plots and plain tables (pandas,
        # polars, DataFrames, Base.Docs.HTML, ...) are both showable as HTML.
        # Only open the browser for interactive plots; otherwise skip this MIME
        # so the value falls through to the REPL's text/plain rendering instead
        # of spuriously launching a browser window.
        if mime == MIME("text/html")
            html = sprint(io -> Base.invokelatest(show, io, mime, x))
            _is_interactive_html(html) || continue
            path = plot_path("html")
            write(path, html)
            _record_history!(PlotEntry(mime, "html", Vector{UInt8}(codeunits(html))))
            _present_file(mime, path)
            return
        end

        ext = mime_to_ext(mime)
        path = plot_path(ext)
        _write_image(path, x, mime)
        _record_history!(PlotEntry(mime, ext, read(path)))
        _present_file(mime, path)
        return
    end
    throw(MethodError(display, (ZedDisplay(), x)))
end

function _register_repush_callback!()
    _CALLBACK_REGISTERED[] && return
    push!(Base.package_callbacks, function (::Base.PkgId)
        _ensure_display_priority!()
    end)
    _CALLBACK_REGISTERED[] = true
end

function _ensure_display_priority!()
    displays = Base.Multimedia.displays
    indices = findall(d -> d isa ZedDisplay, displays)
    if isempty(indices)
        pushdisplay(ZedDisplay())
        return
    end

    keep_idx = indices[1]
    for idx in reverse(indices[2:end])
        splice!(displays, idx)
    end

    keep_idx = findfirst(d -> d isa ZedDisplay, displays)
    keep_idx === nothing && return
    keep_idx == length(displays) && return
    push!(displays, splice!(displays, keep_idx))
end

"""
    register_display!()

Register `ZedDisplay` as a Julia display at the top of the display stack.
"""
function register_display!()
    _ensure_display_priority!()
    return nothing
end

"""
    setup_environment!()

Configure environment variables (e.g., set GKSwstype to "100" for headless plotting)
and ensure the cache directory exists.
"""
const _FIX_MPL_BACKEND_CALLBACK = Ref{Function}(() -> nothing)

function setup_environment!()
    _ensure_plot_files()
    # Force headless backends for Zed
    ENV["GKSwstype"] = "100"
    ENV["MPLBACKEND"] = "Agg"
    _FIX_MPL_BACKEND_CALLBACK[]()
    return nothing
end

function setup_display!(; register_callback::Bool=true)
    setup_environment!()
    register_display!()
    register_callback && _register_repush_callback!()
    return nothing
end

"""
    open_pane([ext])

Manually open the Zed plot pane. Without arguments, reopens the most recently
opened plot file (falling back to PNG). Optionally pass a format extension such
as `"png"`, `"svg"`, `"jpg"`, or `"gif"`.
"""
function open_pane(ext::Union{Nothing,AbstractString}=nothing)
    _ensure_plot_files()
    path = if ext !== nothing
        plot_path(ext)
    elseif !isempty(_LAST_OPENED_PATH[]) && isfile(_LAST_OPENED_PATH[])
        _LAST_OPENED_PATH[]
    else
        plot_path("png")
    end
    if _open_viewer(path)
        _LAST_OPENED_PATH[] = path
        printstyled("[Zed] plot pane opened: $(path)\n"; color=:cyan)
    else
        printstyled("[Zed] could not open viewer (is 'zed' in your PATH?)\n"; color=:red)
    end
    return nothing
end

function __init__()
    !isinteractive() && return
    _AUTO_INIT[] || return
    setup_display!()
end

end # module
