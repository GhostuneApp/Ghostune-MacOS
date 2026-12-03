"""Bridge between the Swift app and yt-dlp.

Every public function takes a JSON string and returns a JSON string:
  {"ok": true, ...data}  or  {"ok": false, "error": "message"}
"""
import json
import os
import traceback

try:
    import certifi  # iOS Python has no system CA store

    os.environ.setdefault("SSL_CERT_FILE", certifi.where())
except Exception:  # pragma: no cover
    pass


class _Logger:
    def __init__(self):
        self.lines = []

    def debug(self, msg):
        pass

    def info(self, msg):
        pass

    def warning(self, msg):
        self.lines.append(msg)

    def error(self, msg):
        self.lines.append(msg)


def _base_opts(args):
    opts = {
        "quiet": True,
        "no_warnings": True,
        "noprogress": True,
        "logger": _Logger(),
        "socket_timeout": 30,
        "retries": 3,
    }
    cookies = args.get("cookies")
    if cookies and os.path.exists(cookies):
        opts["cookiefile"] = cookies
    return opts


def _wrap(fn):
    def inner(payload):
        try:
            args = json.loads(payload) if payload else {}
            result = fn(args)
            result["ok"] = True
            return json.dumps(result)
        except Exception as exc:  # noqa: BLE001
            msg = str(exc) or exc.__class__.__name__
            return json.dumps({"ok": False, "error": msg, "trace": traceback.format_exc()})

    inner.__name__ = fn.__name__
    return inner


@_wrap
def version(args):
    import yt_dlp

    return {"version": yt_dlp.version.__version__, "path": os.path.dirname(yt_dlp.__file__)}


@_wrap
def list_collection(args):
    """List the videos of a TikTok collection (or a single video / user)."""
    import yt_dlp

    opts = _base_opts(args)
    opts["extract_flat"] = "in_playlist"
    with yt_dlp.YoutubeDL(opts) as ydl:
        info = ydl.extract_info(args["url"], download=False)

    entries = []
    if info.get("_type") == "playlist" or "entries" in info:
        raw = list(info.get("entries") or [])
    else:
        raw = [info]

    for e in raw:
        if not e:
            continue
        vid = str(e.get("id") or "")
        if not vid:
            continue
        # flat entries carry the page URL in "url"; fully extracted ones carry the media URL there
        url = e.get("webpage_url") or (e.get("url") if e.get("_type") in ("url", "url_transparent") else "") or ""
        if "tiktok.com" not in url:
            url = ""
        if not url.startswith("http"):
            url = f"https://www.tiktok.com/@_/video/{vid}"
        entries.append(
            {
                "id": vid,
                "url": url,
                "title": e.get("title") or e.get("description") or "",
                "uploader": e.get("uploader") or e.get("channel") or "",
            }
        )

    return {
        "id": str(info.get("id") or ""),
        "title": info.get("title") or "Collection",
        "uploader": info.get("uploader") or "",
        "entries": entries,
    }


@_wrap
def download(args):
    """Download one video (its soundtrack is what we keep) into args['dir'].

    Audio extraction to m4a is done on the Swift side with AVFoundation,
    since ffmpeg is not available on iOS.
    """
    import yt_dlp

    out_dir = args["dir"]
    os.makedirs(out_dir, exist_ok=True)
    opts = _base_opts(args)
    opts.update(
        {
            # A video WITH its own soundtrack: it is the real mix heard on TikTok (music +
            # original sound: voice, car, ambience…). TikTok's audio-only format is the bare
            # music track (music.playUrl), without the video's original sound.
            # Low tiers carry 32-48 kb/s audio; 720p and up carry 64 kb/s (the best TikTok
            # gives), so take the best video up to 720p. Only the audio is kept afterwards.
            "format": "best[height<=720][vcodec!=none][acodec!=none]/best[vcodec!=none][acodec!=none]/bestaudio/best",
            "outtmpl": os.path.join(out_dir, "%(id)s.%(ext)s"),
            "overwrites": True,
            "noplaylist": True,
            "writethumbnail": False,
        }
    )
    with yt_dlp.YoutubeDL(opts) as ydl:
        info = ydl.extract_info(args["url"], download=True)
        path = ydl.prepare_filename(info)

    if not os.path.exists(path):
        # extension may have changed after download
        base = os.path.splitext(path)[0]
        for f in os.listdir(out_dir):
            if os.path.join(out_dir, f).startswith(base):
                path = os.path.join(out_dir, f)
                break

    thumb = info.get("thumbnail")
    if not thumb:
        thumbs = info.get("thumbnails") or []
        if thumbs:
            thumb = thumbs[-1].get("url")

    return {
        "id": str(info.get("id")),
        "path": path,
        "title": info.get("track") or info.get("title") or info.get("description") or "",
        "artist": info.get("artist") or (info.get("artists") or [None])[0] or info.get("uploader") or "",
        "uploader": info.get("uploader") or "",
        "description": info.get("description") or "",
        "duration": info.get("duration") or 0,
        "thumbnail": thumb or "",
    }


@_wrap
def download_video(args):
    """Download a light version of the video (no sound needed) for the Canvas-like background."""
    import yt_dlp

    out_dir = args["dir"]
    os.makedirs(out_dir, exist_ok=True)
    opts = _base_opts(args)
    opts.update(
        {
            # HEVC 720p is ~1.5 MB and plays natively on iPhone; fall back to H.264
            "format": "best[vcodec=h265][height<=720]/best[vcodec=h264][height<=720]/best[vcodec!=none][vcodec!=audio]/best",
            "outtmpl": os.path.join(out_dir, "%(id)s.%(ext)s"),
            "overwrites": True,
            "noplaylist": True,
        }
    )
    with yt_dlp.YoutubeDL(opts) as ydl:
        info = ydl.extract_info(args["url"], download=True)
        path = ydl.prepare_filename(info)
    return {"id": str(info.get("id")), "path": path}
