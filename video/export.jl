# Background FFmpeg filtergraph compiler and multi-preset exporter for Ladder's
# video editor. Compiles a `Cut` (with Skia-rendered text/caption overlays) into
# a single FFmpeg filtergraph and manages asynchronous background export jobs.

@use Printf: @sprintf
@use "github.com/jkroso/Prospects.jl" @def
@use "./cut" => Cuts
@use "./media" => Media
@use "./compose" => Compose
@use "../files/whole_file" write_beside
@use "./programs" tool mp4_encoder encoder_options about_encoder

# --- presets & data types ------------------------------------------------------------

const PRESETS = ("mp4", "prores", "webm", "audio", "png", "srt")

"Return the canonical file extension (including leading dot) for an export preset."
function preset_ext(preset::AbstractString)::String
  p = lowercase(strip(String(preset)))
  if p == "mp4"
    return ".mp4"
  elseif p == "prores"
    return ".mov"
  elseif p == "webm"
    return ".webm"
  elseif p == "audio"
    return ".m4a"
  elseif p == "png"
    return ".png"
  elseif p == "srt"
    return ".srt"
  else
    error("Unsupported export preset '$preset' (expected one of $(join(PRESETS, ", ")))")
  end
end

"A pre-rendered transparent Skia PNG overlay (text title or caption cue) placed on the timeline."
@def struct OverlaySpec
  path::String = ""
  t_start::Float64 = 0.0
  t_end::Float64 = 0.0
  opacity::Float64 = 1.0
  fade_in::Float64 = 0.0
  fade_out::Float64 = 0.0
  track::String = "v1"
  order::Int = 0
end

"Tracks a synchronous or asynchronous background export job."
@def mutable struct ExportJob
  out_path::String = ""
  preset::String = "mp4"
  process::Any = nothing
  progress_file::String = ""
  err_file::String = ""
  temp_dir::String = ""
  total_dur::Float64 = 0.0
  progress::Float64 = 0.0
  done::Bool = false
  ok::Bool = false
  problem::String = ""
  fallback_args::Union{Nothing,Vector{String}} = nothing
  note::String = ""          # what a person should know of the file, such as a codec that some players don't play
end

# --- small pure helpers --------------------------------------------------------------

"Format a finite real number concisely for FFmpeg filter strings without scientific notation."
function _ffnum(x::Real)::String
  f = Float64(x)
  (!isfinite(f) || abs(f) < 1e-9) && return "0"
  s = @sprintf("%.6f", f)
  s = rstrip(s, '0')
  s = rstrip(s, '.')
  (isempty(s) || s == "-0") ? "0" : s
end

"Format `cut.bg` hex colour as FFmpeg `0xRRGGBB`."
function _bg_hex(bg::AbstractString)::String
  r, g, b, _ = Compose.parse_hex_rgba(bg, (0x00, 0x00, 0x00, 0xff))
  "0x" * lowercase(bytes2hex(UInt8[r, g, b]))
end

"Return the active export time range `(t0, t1)` in seconds."
function export_range(cut::Cuts.Cut; work_only::Bool=false)::Tuple{Float64,Float64}
  if work_only && cut.work !== nothing
    return (Float64(cut.work[1]), Float64(cut.work[2]))
  end
  (0.0, Cuts.duration(cut))
end

"""
Build an FFmpeg `atempo` filter chain for arbitrary positive `speed` by chaining
factors within FFmpeg's `[0.5, 2.0]` per-stage range. Returns `""` for `1.0`.
"""
function atempo_chain(speed::Real)::String
  s = Float64(speed)
  (isfinite(s) && s > 0.0) || error("speed must be finite and > 0, got $speed")
  abs(s - 1.0) < 1e-6 && return ""

  parts = String[]
  rem = s
  while rem > 2.0 + 1e-9
    push!(parts, "atempo=2.0")
    rem /= 2.0
  end
  while rem < 0.5 - 1e-9
    push!(parts, "atempo=0.5")
    rem /= 0.5
  end
  if abs(rem - 1.0) >= 1e-6 || isempty(parts)
    r = round(rem; digits=6)
    push!(parts, "atempo=$(r)")
  end
  join(parts, ",")
end

"Load cues for a `:captions` clip from inline `clip.cues` or an external `.srt` file."
function _clip_cues(clip::Cuts.Clip, base_dir::AbstractString)::Vector{Cuts.CaptionCue}
  !isempty(clip.cues) && return clip.cues
  isempty(strip(clip.src)) && return Cuts.CaptionCue[]
  p = Media.resolve_path(clip.src, base_dir)
  isfile(p) || return Cuts.CaptionCue[]
  try
    Cuts.parse_srt(read(p, String))
  catch
    Cuts.CaptionCue[]
  end
end

"Default audio stream probe used by `build_ffmpeg_args` when `has_audio_fn` is omitted."
function _default_has_audio(path::AbstractString)::Bool
  isfile(path) || return false
  try
    Media.probe(path).has_audio
  catch
    false
  end
end

"Append an optional signed offset to an FFmpeg expression string."
function _offset_expr(base::AbstractString, delta::Float64)::String
  abs(delta) < 1e-6 && return String(base)
  delta > 0.0 ? "$(base)+$(_ffnum(delta))" : "$(base)-$(_ffnum(-delta))"
end

"Compute FFmpeg `overlay` `(x, y)` expressions matching `Compose._media_pos_offset`."
function _overlay_xy(pos, cw::Int, ch::Int, crop_dx::Float64=0.0, crop_dy::Float64=0.0)::Tuple{String,String}
  if pos isa Tuple{Real,Real}
    ox = isfinite(Float64(pos[1])) ? Float64(pos[1]) : 0.0
    oy = isfinite(Float64(pos[2])) ? Float64(pos[2]) : 0.0
    return (_offset_expr("(W-w)/2", ox + crop_dx), _offset_expr("(H-h)/2", oy + crop_dy))
  end

  preset = pos isa AbstractString ? lowercase(strip(pos)) : ""
  if isempty(preset) || preset == "center" || preset == "middle"
    return (_offset_expr("(W-w)/2", crop_dx), _offset_expr("(H-h)/2", crop_dy))
  end

  margin = 0.04 * min(Float64(cw), Float64(ch))
  m_str = _ffnum(margin)

  x_base, y_base = if preset == "top-left"
    (m_str, m_str)
  elseif preset == "top-right"
    ("W-w-$(m_str)", m_str)
  elseif preset == "bottom-left"
    (m_str, "H-h-$(m_str)")
  elseif preset == "bottom-right"
    ("W-w-$(m_str)", "H-h-$(m_str)")
  elseif preset == "top"
    ("(W-w)/2", m_str)
  elseif preset == "bottom"
    ("(W-w)/2", "H-h-$(m_str)")
  elseif preset == "left"
    (m_str, "(H-h)/2")
  elseif preset == "right"
    ("W-w-$(m_str)", "(H-h)/2")
  else
    ("(W-w)/2", "(H-h)/2")
  end

  (_offset_expr(x_base, crop_dx), _offset_expr(y_base, crop_dy))
end

"Guard relative dash-prefixed paths so FFmpeg does not misparse them as CLI flags."
function _safe_ffpath(p::AbstractString)::String
  s = String(p)
  startswith(s, "-") ? "./" * s : s
end

"Return `false` if `crop` eliminates the entire visible area (matching `Compose`)."
function _crop_visible(crop)::Bool
  crop === nothing && return true
  cl, ct, cr, cb = crop
  cl_f = isfinite(Float64(cl)) ? clamp(Float64(cl), 0.0, 1.0) : 0.0
  ct_f = isfinite(Float64(ct)) ? clamp(Float64(ct), 0.0, 1.0) : 0.0
  cr_f = isfinite(Float64(cr)) ? clamp(Float64(cr), 0.0, 1.0) : 0.0
  cb_f = isfinite(Float64(cb)) ? clamp(Float64(cb), 0.0, 1.0) : 0.0
  (1.0 - cl_f - cr_f) > 1e-4 && (1.0 - ct_f - cb_f) > 1e-4
end

"Append alpha `fade=t=in` / `fade=t=out` stages rebased to output timeline `t0`."
function _push_video_fades!(stages::Vector{String}, c_start::Float64, c_end::Float64,
                            s::Float64, e::Float64, t0::Float64,
                            fade_in::Float64, fade_out::Float64)
  if isfinite(fade_in) && fade_in > 1e-6 && c_start + fade_in > s + 1e-6
    if s <= c_start + 1e-6
      fi_start = max(0.0, c_start - t0)
      push!(stages, "fade=t=in:st=$(_ffnum(fi_start)):d=$(_ffnum(fade_in)):alpha=1")
    else
      fi_start = max(0.0, s - t0)
      fi_dur = (c_start + fade_in) - s
      if fi_dur > 1e-6
        push!(stages, "fade=t=in:st=$(_ffnum(fi_start)):d=$(_ffnum(fi_dur)):alpha=1")
      end
    end
  end
  if isfinite(fade_out) && fade_out > 1e-6 && c_end - fade_out < e - 1e-6
    fo_origin = c_end - fade_out
    if fo_origin >= s - 1e-6
      fo_start = max(0.0, fo_origin - t0)
      push!(stages, "fade=t=out:st=$(_ffnum(fo_start)):d=$(_ffnum(fade_out)):alpha=1")
    else
      fo_start = max(0.0, s - t0)
      fo_dur = c_end - s
      if fo_dur > 1e-6
        push!(stages, "fade=t=out:st=$(_ffnum(fo_start)):d=$(_ffnum(fo_dur)):alpha=1")
      end
    end
  end
end

"Append scale, fit, crop, color fx, blur, RGBA, opacity, and fade stages for a visual clip."
function _append_media_visual_stages!(stages::Vector{String}, clip::Cuts.Clip, cut::Cuts.Cut,
                                      c_start::Float64, c_end::Float64,
                                      s::Float64, e::Float64, t0::Float64)::Tuple{Float64,Float64}
  cw = max(1, cut.width)
  ch = max(1, cut.height)
  sc = (isfinite(clip.scale) && clip.scale > 0.0) ? Float64(clip.scale) : 1.0
  sw = max(1, round(Int, cw * sc))
  sh = max(1, round(Int, ch * sc))

  fit = lowercase(strip(clip.fit))
  if fit == "contain"
    push!(stages, "scale=$(sw):$(sh):force_original_aspect_ratio=decrease")
  else
    push!(stages, "scale=$(sw):$(sh):force_original_aspect_ratio=increase")
    push!(stages, "crop=$(sw):$(sh)")
  end

  in_rgba = false
  crop_dx = 0.0
  crop_dy = 0.0
  if clip.crop !== nothing
    cl, ct, cr, cb = clip.crop
    cl_f = isfinite(Float64(cl)) ? clamp(Float64(cl), 0.0, 1.0) : 0.0
    ct_f = isfinite(Float64(ct)) ? clamp(Float64(ct), 0.0, 1.0) : 0.0
    cr_f = isfinite(Float64(cr)) ? clamp(Float64(cr), 0.0, 1.0) : 0.0
    cb_f = isfinite(Float64(cb)) ? clamp(Float64(cb), 0.0, 1.0) : 0.0
    if cl_f > 1e-6 || ct_f > 1e-6 || cr_f > 1e-6 || cb_f > 1e-6
      rem_w = max(1e-4, 1.0 - cl_f - cr_f)
      rem_h = max(1e-4, 1.0 - ct_f - cb_f)
      rw_s = _ffnum(rem_w)
      rh_s = _ffnum(rem_h)
      cl_s = _ffnum(cl_f)
      ct_s = _ffnum(ct_f)
      # Convert to rgba before cropping so 1px crops are never chroma-rounded down to 0
      push!(stages, "format=rgba")
      in_rgba = true
      push!(stages, "crop=w='max(1,iw*$(rw_s))':h='max(1,ih*$(rh_s))':x='min(iw-max(1,iw*$(rw_s)),iw*$(cl_s))':y='min(ih-max(1,ih*$(rh_s)),ih*$(ct_s))'")
      crop_dx = (cl_f - cr_f) * 0.5 * sw
      crop_dy = (ct_f - cb_f) * 0.5 * sh
    end
  end

  # Color adjustments (brightness, contrast, saturation)
  b_raw = get(clip.fx, "brightness", 0.0)
  c_raw = get(clip.fx, "contrast", 1.0)
  s_raw = get(clip.fx, "saturation", 1.0)
  b = isfinite(b_raw) ? clamp(Float64(b_raw), -1.0, 1.0) : 0.0
  c = isfinite(c_raw) ? clamp(Float64(c_raw), -2.0, 10.0) : 1.0
  sat = isfinite(s_raw) ? clamp(Float64(s_raw), 0.0, 3.0) : 1.0
  if abs(b) > 1e-6 || abs(c - 1.0) > 1e-6 || abs(sat - 1.0) > 1e-6
    # FFmpeg's filter `eq` does the same sums, and it's not in an FFmpeg with no GPL parts, as the one that comes with Ladder
    push!(stages, "format=yuv420p|yuv422p|yuv444p|yuva420p|yuva422p|yuva444p")
    push!(stages, "lutyuv=y='clip((val-127.5)*$(_ffnum(c))+127.5+255*$(_ffnum(b)),0,255)':" *
                  "u='clip((val-128)*$(_ffnum(sat))+128,0,255)':v='clip((val-128)*$(_ffnum(sat))+128,0,255)'")
    in_rgba = false
  end

  if !in_rgba
    push!(stages, "format=rgba")
  end

  # The same blur as in the editor's own picture: a Gaussian one, where the number is its sigma
  blur_raw = get(clip.fx, "blur", 0.0)
  blur_val = isfinite(blur_raw) ? Float64(blur_raw) : 0.0
  if blur_val > 1e-4
    push!(stages, "gblur=sigma=$(_ffnum(min(blur_val, 1024.0)))")
  end

  op = isfinite(clip.opacity) ? clamp(Float64(clip.opacity), 0.0, 1.0) : 1.0
  if op < 1.0 - 1e-6
    push!(stages, "colorchannelmixer=aa=$(_ffnum(op))")
  end

  _push_video_fades!(stages, c_start, c_end, s, e, t0, clip.fade_in, clip.fade_out)

  (crop_dx, crop_dy)
end

# --- overlay preparation -------------------------------------------------------------

"""
Pre-render all enabled `:text` and `:captions` clips overlapping `range` into
transparent Skia PNG overlays inside `temp_dir`, returning `OverlaySpec`s with
unrebased timeline timestamps (`t_start`, `t_end`).
"""
function prepare_overlays(cut::Cuts.Cut, temp_dir::AbstractString;
                          base_dir::AbstractString="",
                          range::Tuple{Float64,Float64}=(0.0, Cuts.duration(cut)))::Vector{OverlaySpec}
  t0, t1 = Float64(range[1]), Float64(range[2])
  !isdir(temp_dir) && mkpath(temp_dir)
  specs = OverlaySpec[]

  for (idx, clip) in enumerate(cut.clips)
    (!clip.on || clip.dur <= 0.0 || Cuts.is_audio_track(clip.track)) && continue
    op = isfinite(clip.opacity) ? clamp(Float64(clip.opacity), 0.0, 1.0) : 0.0
    op <= 1e-4 && continue

    c_start = clip.at
    c_end = clip.at + clip.dur
    (c_end <= t0 + 1e-6 || c_start >= t1 - 1e-6) && continue

    if clip.kind == :text
      isempty(strip(clip.text)) && continue
      png_path = joinpath(String(temp_dir), "ov_$(idx).png")
      Compose.render_overlay_png(clip, cut, png_path)
      fi = isfinite(clip.fade_in) ? max(0.0, Float64(clip.fade_in)) : 0.0
      fo = isfinite(clip.fade_out) ? max(0.0, Float64(clip.fade_out)) : 0.0
      push!(specs, OverlaySpec(png_path, c_start, c_end, op, fi, fo, clip.track, idx))
    elseif clip.kind == :captions
      cues = _clip_cues(clip, base_dir)
      for (cidx, cue) in enumerate(cues)
        isempty(strip(cue.text)) && continue
        qs = max(c_start, clip.at + cue.start)
        qe = min(c_end, clip.at + cue.stop)
        (qe <= qs + 1e-4 || qe <= t0 + 1e-6 || qs >= t1 - 1e-6) && continue
        png_path = joinpath(String(temp_dir), "ov_$(idx)_$(cidx).png")
        Compose.render_overlay_png(clip, cut, png_path; cue=cue)
        fi = (isfinite(clip.fade_in) && clip.fade_in > 0.0 && qs <= c_start + 1e-4) ? min(Float64(clip.fade_in), qe - qs) : 0.0
        fo = (isfinite(clip.fade_out) && clip.fade_out > 0.0 && qe >= c_end - 1e-4) ? min(Float64(clip.fade_out), qe - qs) : 0.0
        push!(specs, OverlaySpec(png_path, qs, qe, op, fi, fo, clip.track, idx))
      end
    end
  end

  specs
end

# --- filtergraph compiler ------------------------------------------------------------

"""
Compile `cut` and pre-rendered `overlays` into an FFmpeg argument vector (excluding
the `ffmpeg` binary and `-y`/`-v`/`-progress` runner flags).

Supports presets `"mp4"`, `"prores"`, `"webm"`, and `"audio"`. `has_audio_fn`
probes whether a video source file carries an audio stream and is injectable for
pure unit tests without real media files.
"""
function build_ffmpeg_args(cut::Cuts.Cut, out_path::AbstractString;
                           base_dir::AbstractString="",
                           overlays::AbstractVector{OverlaySpec}=OverlaySpec[],
                           preset::AbstractString="mp4",
                           work_only::Bool=false,
                           video_codec::Union{Nothing,AbstractString}=nothing,
                           has_audio_fn=nothing)::Vector{String}
  p_norm = lowercase(strip(String(preset)))
  p_norm in ("mp4", "prores", "webm", "audio") ||
    error("build_ffmpeg_args only supports ffmpeg presets (mp4, prores, webm, audio), got '$preset'")

  probe_audio = has_audio_fn === nothing ? _default_has_audio : has_audio_fn
  t0, t1 = export_range(cut; work_only=work_only)
  fps = (isfinite(cut.fps) && cut.fps > 0.0) ? Float64(cut.fps) : 30.0
  dur = max(t1 - t0, 1.0 / max(fps, 1.0))
  dur_str = _ffnum(dur)
  fps_str = _ffnum(fps)

  input_args = String[]
  next_input_idx = Ref(0)
  filter_parts = String[]
  clip_input_idx = Dict{Int,Int}()

  function add_input!(args_prefix::Vector{String}, path::String)::Int
    idx = next_input_idx[]
    next_input_idx[] = idx + 1
    append!(input_args, args_prefix)
    push!(input_args, "-i", _safe_ffpath(path))
    idx
  end

  has_vout = p_norm != "audio"

  # --- Video filtergraph ---
  if has_vout
    cw = max(1, cut.width)
    ch = max(1, cut.height)
    push!(filter_parts, "color=c=$(_bg_hex(cut.bg)):s=$(cw)x$(ch):r=$(fps_str):d=$(dur_str),format=rgba[base0]")

    # Unified visual layer list sorted ascending by (track_order, order, sub_idx)
    visual_items = Tuple{Tuple{Int,Int},Int,Int,Symbol,Any}[]
    sub_idx = 0

    for (idx, clip) in enumerate(cut.clips)
      (!clip.on || clip.dur <= 0.0 || Cuts.is_audio_track(clip.track)) && continue
      (clip.kind == :video || clip.kind == :image) || continue
      isempty(strip(clip.src)) && continue
      _crop_visible(clip.crop) || continue
      op = isfinite(clip.opacity) ? clamp(Float64(clip.opacity), 0.0, 1.0) : 0.0
      op <= 1e-4 && continue
      s = max(clip.at, t0)
      e = min(clip.at + clip.dur, t1)
      e <= s + 1e-6 && continue
      sub_idx += 1
      push!(visual_items, (Cuts.track_order(clip.track), idx, sub_idx, clip.kind, (idx, clip, s, e)))
    end

    for ov in overlays
      isempty(strip(ov.path)) && continue
      op = isfinite(ov.opacity) ? clamp(Float64(ov.opacity), 0.0, 1.0) : 0.0
      op <= 1e-4 && continue
      s = max(ov.t_start, t0)
      e = min(ov.t_end, t1)
      e <= s + 1e-6 && continue
      sub_idx += 1
      push!(visual_items, (Cuts.track_order(ov.track), ov.order, sub_idx, :overlay, (ov, s, e)))
    end

    sort!(visual_items; by=item -> (item[1], item[2], item[3]))

    base_idx = 0
    v_idx = 0

    for (_, _, _, kind, payload) in visual_items
      v_label = "v$(v_idx)"
      v_idx += 1

      if kind == :video
        idx, clip, s, e = payload
        resolved = Media.resolve_path(clip.src, base_dir)
        in_idx = add_input!(String[], resolved)
        clip_input_idx[idx] = in_idx

        speed = (isfinite(clip.speed) && clip.speed > 0.0) ? Float64(clip.speed) : 1.0
        src_in = max(0.0, clip.in_pt + (s - clip.at) * speed)
        src_out = clip.in_pt + (e - clip.at) * speed
        out_s = s - t0
        out_e = e - t0

        stages = String[
          "trim=start=$(_ffnum(src_in)):end=$(_ffnum(src_out))",
          "setpts=(PTS-STARTPTS)/$(_ffnum(speed))+$(_ffnum(out_s))/TB",
          "fps=$(fps_str)",
        ]
        crop_dx, crop_dy = _append_media_visual_stages!(stages, clip, cut, clip.at, clip.at + clip.dur, s, e, t0)
        push!(filter_parts, "[$(in_idx):v]" * join(stages, ",") * "[$(v_label)]")

        ox_expr, oy_expr = _overlay_xy(clip.pos, cw, ch, crop_dx, crop_dy)
        next_base = base_idx + 1
        push!(filter_parts, "[base$(base_idx)][$(v_label)]overlay=$(ox_expr):$(oy_expr):enable='between(t,$(_ffnum(out_s)),$(_ffnum(out_e)))':eof_action=pass[base$(next_base)]")
        base_idx = next_base

      elseif kind == :image
        _, clip, s, e = payload
        resolved = Media.resolve_path(clip.src, base_dir)
        in_idx = add_input!(["-loop", "1", "-t", _ffnum(e - s)], resolved)

        out_s = s - t0
        out_e = e - t0

        stages = String[
          "fps=$(fps_str)",
          "setpts=PTS-STARTPTS+$(_ffnum(out_s))/TB",
        ]
        crop_dx, crop_dy = _append_media_visual_stages!(stages, clip, cut, clip.at, clip.at + clip.dur, s, e, t0)
        push!(filter_parts, "[$(in_idx):v]" * join(stages, ",") * "[$(v_label)]")

        ox_expr, oy_expr = _overlay_xy(clip.pos, cw, ch, crop_dx, crop_dy)
        next_base = base_idx + 1
        push!(filter_parts, "[base$(base_idx)][$(v_label)]overlay=$(ox_expr):$(oy_expr):enable='between(t,$(_ffnum(out_s)),$(_ffnum(out_e)))':eof_action=pass[base$(next_base)]")
        base_idx = next_base

      elseif kind == :overlay
        ov, s, e = payload
        in_idx = add_input!(["-loop", "1", "-t", _ffnum(e - s)], ov.path)

        out_s = s - t0
        out_e = e - t0

        stages = String[
          "fps=$(fps_str)",
          "setpts=PTS-STARTPTS+$(_ffnum(out_s))/TB",
          "format=rgba",
        ]
        op = clamp(Float64(ov.opacity), 0.0, 1.0)
        if op < 1.0 - 1e-6
          push!(stages, "colorchannelmixer=aa=$(_ffnum(op))")
        end
        _push_video_fades!(stages, ov.t_start, ov.t_end, s, e, t0, ov.fade_in, ov.fade_out)

        push!(filter_parts, "[$(in_idx):v]" * join(stages, ",") * "[$(v_label)]")
        next_base = base_idx + 1
        push!(filter_parts, "[base$(base_idx)][$(v_label)]overlay=0:0:enable='between(t,$(_ffnum(out_s)),$(_ffnum(out_e)))':eof_action=pass[base$(next_base)]")
        base_idx = next_base
      end
    end

    pix_fmt = p_norm == "prores" ? "yuv422p10le" : "yuv420p"
    push!(filter_parts, "[base$(base_idx)]format=$(pix_fmt)[vout]")
  end

  # --- Audio filtergraph ---
  audio_items = Tuple{Int,Cuts.Clip,Float64,Float64,String}[]
  for (idx, clip) in enumerate(cut.clips)
    (!clip.on || clip.muted || clip.dur <= 0.0) && continue
    (clip.kind == :audio || clip.kind == :video) || continue
    isempty(strip(clip.src)) && continue

    s = max(clip.at, t0)
    e = min(clip.at + clip.dur, t1)
    e <= s + 1e-6 && continue

    resolved = Media.resolve_path(clip.src, base_dir)
    if clip.kind == :video && !probe_audio(resolved)
      continue
    end
    push!(audio_items, (idx, clip, s, e, resolved))
  end

  has_aout = false
  if isempty(audio_items)
    if p_norm == "audio"
      push!(filter_parts, "anullsrc=r=48000:cl=stereo,atrim=0:$(dur_str)[aout]")
      has_aout = true
    end
  else
    has_aout = true
    a_labels = String[]
    multi = length(audio_items) > 1

    for (a_i, (idx, clip, s, e, resolved)) in enumerate(audio_items)
      in_idx = if haskey(clip_input_idx, idx)
        clip_input_idx[idx]
      else
        new_idx = add_input!(String[], resolved)
        clip_input_idx[idx] = new_idx
        new_idx
      end

      speed = (isfinite(clip.speed) && clip.speed > 0.0) ? Float64(clip.speed) : 1.0
      src_in = max(0.0, clip.in_pt + (s - clip.at) * speed)
      src_out = clip.in_pt + (e - clip.at) * speed
      c_end = clip.at + clip.dur

      stages = String[
        "atrim=start=$(_ffnum(src_in)):end=$(_ffnum(src_out))",
        "asetpts=PTS-STARTPTS",
      ]

      atempo = atempo_chain(speed)
      !isempty(atempo) && push!(stages, atempo)

      gdb = isfinite(clip.gain_db) ? clamp(Float64(clip.gain_db), -120.0, 60.0) : 0.0
      gain = 10.0^(gdb / 20.0)
      push!(stages, "volume=$(_ffnum(gain))")

      if isfinite(clip.fade_in) && clip.fade_in > 1e-6 && clip.at + clip.fade_in > s + 1e-6
        fi_dur = s <= clip.at + 1e-6 ? Float64(clip.fade_in) : (clip.at + clip.fade_in) - s
        if fi_dur > 1e-6
          push!(stages, "afade=t=in:st=0:d=$(_ffnum(fi_dur))")
        end
      end
      if isfinite(clip.fade_out) && clip.fade_out > 1e-6 && c_end - clip.fade_out < e - 1e-6
        fo_origin = c_end - clip.fade_out
        if fo_origin >= s - 1e-6
          fo_st = max(0.0, fo_origin - s)
          push!(stages, "afade=t=out:st=$(_ffnum(fo_st)):d=$(_ffnum(clip.fade_out))")
        else
          fo_dur = c_end - s
          if fo_dur > 1e-6
            push!(stages, "afade=t=out:st=0:d=$(_ffnum(fo_dur))")
          end
        end
      end

      push!(stages, "aresample=48000,aformat=sample_fmts=fltp:sample_rates=48000:channel_layouts=stereo")

      delay_ms = round(Int, max(0.0, (s - t0) * 1000.0))
      push!(stages, "adelay=$(delay_ms):all=1")
      push!(stages, "apad=whole_dur=$(dur_str)")

      if multi
        lbl = "a$(a_i - 1)"
        push!(a_labels, "[$(lbl)]")
        push!(filter_parts, "[$(in_idx):a]" * join(stages, ",") * "[$(lbl)]")
      else
        push!(stages, "atrim=0:$(dur_str)")
        push!(filter_parts, "[$(in_idx):a]" * join(stages, ",") * "[aout]")
      end
    end

    if multi
      n_a = length(a_labels)
      push!(filter_parts, join(a_labels, "") * "amix=inputs=$(n_a):duration=first:dropout_transition=0:normalize=0,atrim=0:$(dur_str)[aout]")
    end
  end

  # --- Assemble full FFmpeg argument vector ---
  args = copy(input_args)
  push!(args, "-filter_complex", join(filter_parts, ";"))

  if has_vout
    push!(args, "-map", "[vout]")
  else
    push!(args, "-vn")
  end

  if has_aout
    push!(args, "-map", "[aout]")
  elseif has_vout
    push!(args, "-an")
  end

  if p_norm == "mp4"
    vcodec = if video_codec !== nothing && !isempty(strip(String(video_codec)))
      String(strip(String(video_codec)))
    elseif Sys.isapple()
      "h264_videotoolbox"
    else
      "libx264"
    end

    if vcodec == "h264_videotoolbox"
      append!(args, ["-c:v", "h264_videotoolbox", "-b:v", "8M"])
    elseif vcodec == "libx264"
      append!(args, ["-c:v", "libx264", "-crf", "18", "-preset", "veryfast"])
    else
      append!(args, encoder_options(vcodec; w=cut.width, h=cut.height, fps=(isfinite(cut.fps) && cut.fps > 0 ? cut.fps : 30)))
    end

    if has_aout
      append!(args, ["-c:a", "aac", "-b:a", "192k"])
    end
    append!(args, ["-movflags", "+faststart"])

  elseif p_norm == "prores"
    append!(args, ["-c:v", "prores_ks", "-profile:v", "2"])
    if has_aout
      append!(args, ["-c:a", "pcm_s16le"])
    end

  elseif p_norm == "webm"
    append!(args, ["-c:v", "libvpx-vp9", "-crf", "30", "-b:v", "0"])
    if has_aout
      append!(args, ["-c:a", "libopus"])
    end

  elseif p_norm == "audio"
    append!(args, ["-c:a", "aac", "-b:a", "192k"])
  end

  push!(args, _safe_ffpath(out_path))
  args
end

# --- async export runner -------------------------------------------------------------

"Safely remove a temporary export directory."
function _cleanup_temp_dir(dir::AbstractString)
  isempty(dir) && return nothing
  try
    isdir(dir) && rm(dir; recursive=true, force=true)
  catch
  end
  nothing
end

"Parse the latest encoded timestamp (in seconds) from an FFmpeg `-progress` file."
function _parse_progress_sec(progress_file::AbstractString)::Union{Nothing,Float64}
  isfile(progress_file) || return nothing
  content = try
    open(progress_file, "r") do io
      sz = filesize(io)
      sz > 4096 && seek(io, sz - 4096)
      read(io, String)
    end
  catch
    return nothing
  end
  isempty(content) && return nothing

  latest_sec::Union{Nothing,Float64} = nothing
  for line in eachline(IOBuffer(content))
    s = strip(line)
    if startswith(s, "out_time_us=")
      v = tryparse(Int64, @view s[13:end])
      if v !== nothing && v >= 0
        latest_sec = Float64(v) / 1_000_000.0
      end
    elseif startswith(s, "out_time_ms=")
      # FFmpeg's -progress reports out_time_ms in microseconds as well
      v = tryparse(Int64, @view s[13:end])
      if v !== nothing && v >= 0
        latest_sec = Float64(v) / 1_000_000.0
      end
    end
  end
  latest_sec
end

"Collect and sort caption cues across enabled `:captions` clips for SRT export."
function _collect_srt_cues(cut::Cuts.Cut, base_dir::AbstractString, work_only::Bool)::Vector{Cuts.CaptionCue}
  use_work = work_only && cut.work !== nothing
  t0, t1 = use_work ? (Float64(cut.work[1]), Float64(cut.work[2])) : (0.0, Inf)
  out = Cuts.CaptionCue[]

  for clip in cut.clips
    (!clip.on || clip.kind != :captions || clip.dur <= 0.0) && continue
    c_end = clip.at + clip.dur
    for cue in _clip_cues(clip, base_dir)
      qs = max(clip.at, clip.at + cue.start)
      qe = min(c_end, clip.at + cue.stop)
      qe <= qs + 1e-4 && continue
      if use_work
        cs = max(qs, t0)
        ce = min(qe, t1)
        ce <= cs + 1e-4 && continue
        push!(out, Cuts.CaptionCue(cs - t0, ce - t0, cue.text))
      else
        push!(out, Cuts.CaptionCue(qs, qe, cue.text))
      end
    end
  end

  sort!(out; by=c -> (c.start, c.stop))
  out
end

"""
Start an export of `cut` to `out_path` using `preset` (`"mp4"`, `"prores"`,
`"webm"`, `"audio"`, `"png"`, or `"srt"`).

`"png"` and `"srt"` complete synchronously and return a finished `ExportJob`.
Video/audio presets spawn FFmpeg asynchronously in the background; advance them
with `poll!(job)` or wait to completion with `wait_export!(job)`.
"""
function start_export(cut::Cuts.Cut, out_path::AbstractString;
                      base_dir::AbstractString="",
                      preset::AbstractString="mp4",
                      work_only::Bool=false,
                      at::Real=0.0)::ExportJob
  p_norm = lowercase(strip(String(preset)))
  p_norm in PRESETS || error("Unsupported export preset '$preset' (expected one of $(join(PRESETS, ", ")))")

  target = abspath(String(out_path))
  parent = dirname(target)
  !isdir(parent) && mkpath(parent)

  if p_norm == "png"
    Compose.render_frame(cut, at, target; base_dir=base_dir)
    return ExportJob(
      out_path=target, preset="png", process=nothing,
      progress_file="", err_file="", temp_dir="",
      total_dur=0.0, progress=1.0, done=true, ok=true, problem="", fallback_args=nothing,
    )
  elseif p_norm == "srt"
    cues = _collect_srt_cues(cut, base_dir, work_only)
    write_beside(target, Cuts.format_srt(cues))
    return ExportJob(
      out_path=target, preset="srt", process=nothing,
      progress_file="", err_file="", temp_dir="",
      total_dur=0.0, progress=1.0, done=true, ok=true, problem="", fallback_args=nothing,
    )
  end

  t0, t1 = export_range(cut; work_only=work_only)
  fps = (isfinite(cut.fps) && cut.fps > 0.0) ? Float64(cut.fps) : 30.0
  total_dur = max(t1 - t0, 1.0 / max(fps, 1.0))

  temp_dir = mktempdir()
  progress_file = joinpath(temp_dir, "progress.txt")
  err_file = joinpath(temp_dir, "stderr.log")

  try
    overlays = p_norm == "audio" ? OverlaySpec[] : prepare_overlays(cut, temp_dir; base_dir=base_dir, range=(t0, t1))

    audio_cache = Dict{String,Bool}()
    cached_has_audio = function(p::AbstractString)
      key = String(p)
      get!(audio_cache, key) do
        _default_has_audio(key)
      end
    end

    ffmpeg = tool("ffmpeg")
    # A Mac's own encoder is chosen with the arguments. Elsewhere it's the best that this ffmpeg has.
    codec = p_norm == "mp4" && !Sys.isapple() ? mp4_encoder(ffmpeg) : nothing

    prefix = String["-y", "-v", "error", "-progress", progress_file]
    core_args = build_ffmpeg_args(cut, target; base_dir=base_dir, overlays=overlays,
                                  preset=p_norm, work_only=work_only, video_codec=codec, has_audio_fn=cached_has_audio)
    full_args = vcat(prefix, core_args)

    fallback_args::Union{Nothing,Vector{String}} = nothing
    # Windows has no encoder of its own in the editions with an N in their name
    second = p_norm != "mp4" ? nothing : Sys.isapple() ? "libx264" : codec == "h264_mf" ? "libvpx-vp9" : nothing
    if second !== nothing
      fb_core = build_ffmpeg_args(cut, target; base_dir=base_dir, overlays=overlays,
                                  preset=p_norm, work_only=work_only, video_codec=second,
                                  has_audio_fn=cached_has_audio)
      fallback_args = vcat(prefix, fb_core)
    end

    cmd = ignorestatus(`$ffmpeg $full_args`)
    proc = run(pipeline(cmd; stdin=devnull, stdout=devnull, stderr=err_file); wait=false)

    return ExportJob(
      out_path=target, preset=p_norm, process=proc,
      progress_file=progress_file, err_file=err_file, temp_dir=temp_dir,
      total_dur=total_dur, progress=0.0, done=false, ok=false, problem="",
      fallback_args=fallback_args, note=codec === nothing ? "" : about_encoder(codec),
    )
  catch
    _cleanup_temp_dir(temp_dir)
    rethrow()
  end
end

"""
Poll an in-flight `ExportJob`, updating `job.progress` and handling completion,
a second try with another encoder when the system's own fails, or error cleanup.
Returns `true` once `job.done` is `true`.
"""
function poll!(job::ExportJob)::Bool
  job.done && return true
  if job.process === nothing
    job.done = true
    return true
  end

  sec = _parse_progress_sec(job.progress_file)
  if sec !== nothing
    job.progress = clamp(sec / max(job.total_dur, 0.01), 0.0, 0.99)
  end

  if process_exited(job.process)
    if success(job.process)
      _cleanup_temp_dir(job.temp_dir)
      job.progress = 1.0
      job.done = true
      job.ok = true
      job.problem = ""
      job.fallback_args = nothing
      return true
    elseif job.fallback_args !== nothing
      fb = job.fallback_args
      job.fallback_args = nothing
      isfile(job.progress_file) && try rm(job.progress_file; force=true) catch end
      job.progress = 0.0
      try
        cmd = ignorestatus(`$(tool("ffmpeg")) $fb`)
        "libvpx-vp9" in fb && (job.note = about_encoder("libvpx-vp9"))
        job.process = run(pipeline(cmd; stdin=devnull, stdout=devnull, stderr=job.err_file); wait=false)
        return false
      catch e
        _cleanup_temp_dir(job.temp_dir)
        job.done = true
        job.ok = false
        job.problem = "Fallback export failed to start: $(sprint(showerror, e))"
        return true
      end
    else
      msg = isfile(job.err_file) ? String(strip(try read(job.err_file, String) catch; "" end)) : ""
      if isempty(msg)
        msg = "ffmpeg failed (exit code $(job.process.exitcode))"
      end
      _cleanup_temp_dir(job.temp_dir)
      job.done = true
      job.ok = false
      job.problem = msg
      return true
    end
  end

  false
end

"Cancel a running `ExportJob`, terminating FFmpeg and cleaning up temporary files."
function cancel!(job::ExportJob)::ExportJob
  job.done && return job
  if job.process !== nothing
    try
      if !process_exited(job.process)
        kill(job.process)
        t_end = time() + 0.5
        while !process_exited(job.process) && time() < t_end
          sleep(0.02)
        end
        if !process_exited(job.process)
          kill(job.process, Base.SIGKILL)
          t_kill = time() + 0.5
          while !process_exited(job.process) && time() < t_kill
            sleep(0.02)
          end
        end
      end
    catch
    end
  end
  job.fallback_args = nothing
  _cleanup_temp_dir(job.temp_dir)
  job.done = true
  job.ok = false
  job.problem = "Cancelled"
  job
end

"Block until `job` finishes (or `timeout` seconds elapse), returning `job`."
function wait_export!(job::ExportJob; timeout::Real=120.0)::ExportJob
  deadline = time() + Float64(timeout)
  while !poll!(job)
    if time() > deadline
      cancel!(job)
      job.problem = "Export timed out after $(timeout)s"
      break
    end
    sleep(0.05)
  end
  job
end
