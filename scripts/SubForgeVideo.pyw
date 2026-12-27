"""Desktop companion for videos the user has permission to download and convert."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import threading
import tkinter as tk
from tkinter import filedialog, messagebox, simpledialog, ttk

VIDEO = {".mkv", ".mp4", ".webm", ".mov", ".m4v", ".avi", ".ts"}
TEXT = {"ass", "ssa", "subrip", "webvtt", "mov_text", "text"}


def run(tool, *args):
    exe = shutil.which(tool)
    if not exe:
        raise RuntimeError(f"{tool} bulunamadı. FFmpeg'i PATH'e ekleyin.")
    result = subprocess.run(
        [exe, "-v", "error", "-protocol_whitelist", "file", *args],
        capture_output=True, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
    )
    if result.returncode:
        raise RuntimeError(result.stderr.decode("utf-8", "replace")[-700:])
    return result.stdout


def prepare(source, folder):
    source, folder = Path(source).resolve(), Path(folder).resolve()
    if source.suffix.lower() not in VIDEO or not source.is_file():
        raise ValueError("Bir video dosyası seçin.")
    streams = json.loads(run("ffprobe", "-show_streams", "-of", "json", source))["streams"]
    video = next(s for s in streams if s["codec_type"] == "video" and not s.get("disposition", {}).get("attached_pic"))
    captions = [s for s in streams if s["codec_type"] == "subtitle" and s["codec_name"] in TEXT]
    target = folder / (source.stem + ".SubForge.mp4")
    if target.exists():
        raise FileExistsError(f"Çıktı zaten var: {target}")
    args = ["-nostdin", "-n", "-i", source, "-map", f"0:{video['index']}", "-map", "0:a:0?"]
    for stream in captions:
        args.extend(["-map", f"0:{stream['index']}"])
    if video["codec_name"] == "h264" and video.get("pix_fmt") == "yuv420p":
        args.extend(["-c:v", "copy"])
    else:
        args.extend(["-c:v", "libx264", "-preset", "fast", "-crf", "19", "-pix_fmt", "yuv420p",
                     "-vf", "pad=ceil(iw/2)*2:ceil(ih/2)*2"])
    args.extend(["-c:a", "aac", "-ac", "2", "-b:a", "192k", "-c:s", "mov_text", "-movflags", "+faststart"])
    with tempfile.TemporaryDirectory(dir=folder) as temp:
        movie = Path(temp) / target.name
        run("ffmpeg", *args, movie)
        # Preserve ASS positioning and effects separately from MP4 timed text.
        for stream in captions:
            if stream["codec_name"] in {"ass", "ssa"}:
                n = stream["index"]
                sidecar = movie.with_suffix(f".{n}.ass")
                run("ffmpeg", "-nostdin", "-n", "-i", source, "-map", f"0:{n}", "-c:s", "ass", sidecar)
                if not (folder / sidecar.name).exists():
                    sidecar.rename(folder / sidecar.name)
        movie.rename(target)
    return target


def launch(value):
    exe = Path(os.environ.get("ProgramFiles", r"C:\Program Files")) / "qBittorrent" / "qbittorrent.exe"
    if not exe.is_file():
        raise FileNotFoundError("qBittorrent bulunamadı.")
    if not value.startswith("magnet:?xt=urn:"):
        file = Path(value).resolve()
        if file.suffix.lower() != ".torrent" or not file.is_file():
            raise ValueError("Geçerli bir torrent dosyası veya magnet bağlantısı seçin.")
        value = str(file)
    subprocess.Popen([str(exe), value])


def main():
    root = tk.Tk()
    root.title("SubForge · Video")
    root.resizable(False, False)
    body = ttk.Frame(root, padding=24)
    body.pack()
    status = tk.StringVar(value="Tamamlanmış videoyu seçin.")
    ttk.Label(body, text="iPhone için video hazırla", font=("Segoe UI", 16, "bold")).pack(anchor="w")
    ttk.Label(body, text="Yalnızca indirme ve dönüştürme izniniz olan videolar.").pack(anchor="w", pady=8)

    def torrent(magnet):
        value = (simpledialog.askstring("qBittorrent", "Magnet") if magnet else
                 filedialog.askopenfilename(filetypes=[("Torrent", "*.torrent")]))
        if value:
            try:
                launch(value.strip())
                status.set("qBittorrent tamamlandığında videoyu seçin.")
            except Exception as error:
                messagebox.showerror("qBittorrent", str(error))

    def convert(source=None, output=None):
        source = source or filedialog.askopenfilename(filetypes=[("Video", " ".join("*" + e for e in sorted(VIDEO)))])
        if not source:
            return
        output = output or filedialog.askdirectory(title="MP4 hedefi · iPhone Dosyalar’dan eriştiğiniz bir klasör seçin")
        if not output:
            return
        button.configure(state="disabled")
        status.set("Video hazırlanıyor…")

        def worker():
            try:
                path = Path(source)
                files = sorted(p for p in path.rglob("*") if p.suffix.lower() in VIDEO and
                               not p.name.endswith(".SubForge.mp4")) if path.is_dir() else [path]
                if not files:
                    raise ValueError("Video bulunamadı.")
                for file in files:
                    prepare(file, output)
                message = f"{len(files)} video hazır. iPhone’da Video aç → Dosyalar\n{output}"
            except Exception as error:
                message = str(error) or "Video okunamadı."
            root.after(0, lambda: (status.set(message), button.configure(state="normal")))
        threading.Thread(target=worker, daemon=True).start()

    for name, action in [("Torrent dosyasını qBittorrent ile aç", lambda: torrent(False)),
                         ("Magnet bağlantısını qBittorrent ile aç", lambda: torrent(True)),
                         ("Tamamlanan videoyu MP4 yap", convert)]:
        button = ttk.Button(body, text=name, command=action, padding=8)
        button.pack(fill="x", pady=4)

    def hook():
        folder = filedialog.askdirectory(title="Otomatik MP4 hedefi")
        if folder:
            command = f'"{sys.executable}" "{Path(__file__).resolve()}" "%F" "{folder}"'
            root.clipboard_clear()
            root.clipboard_append(command)
            status.set("Komut kopyalandı. qBittorrent → Seçenekler → İndirmeler → Torrent tamamlandığında harici program çalıştır alanına yapıştırın.")

    ttk.Button(body, text="Otomatik dönüşüm komutunu kopyala", command=hook).pack(fill="x", pady=4)
    ttk.Label(body, textvariable=status, wraplength=370).pack(anchor="w", pady=10)
    if len(sys.argv) == 3:
        root.after(100, lambda: convert(sys.argv[1], sys.argv[2]))
    root.mainloop()


if __name__ == "__main__":
    main()
