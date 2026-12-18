import json
import re
import subprocess
import uuid
from pathlib import Path
from typing import Dict, List

from fastapi import BackgroundTasks, FastAPI, File, Form, HTTPException, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel

ROOT = Path("storage")
UPLOADS = ROOT / "uploads"
EXPORTS = ROOT / "exports"
DB_FILE = ROOT / "projects.json"
for folder in (ROOT, UPLOADS, EXPORTS):
    folder.mkdir(parents=True, exist_ok=True)

app = FastAPI(title="MasterCut Cloud Render API")
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)
app.mount("/media", StaticFiles(directory=str(ROOT)), name="media")

JOBS: Dict[str, Dict[str, str]] = {}


class ClipSchema(BaseModel):
    id: str
    server_filename: str
    display_name: str = "Clip"
    start_sec: float = 0.0
    end_sec: float = 5.0
    speed: float = 1.0
    volume: float = 1.0
    muted: bool = False


class AudioTrackSchema(BaseModel):
    id: str
    server_filename: str
    title: str = "Audio"
    category: str = "music"
    timeline_offset_sec: float = 0.0
    volume: float = 0.8
    muted: bool = False


class ProjectSchema(BaseModel):
    id: str
    title: str = "Untitled Edit"
    aspect_ratio: str = "9:16"
    clips: List[ClipSchema] = []
    audio_tracks: List[AudioTrackSchema] = []
    overlay_text: str = ""
    filter_preset: str = "none"
    brightness: float = 0.0
    contrast: float = 1.0
    saturation: float = 1.0
    resolution: str = "1080p"
    fps: int = 30
    updated_at: str = ""


def _read_db() -> Dict[str, List[dict]]:
    if not DB_FILE.exists():
        return {}
    return json.loads(DB_FILE.read_text(encoding="utf-8"))


def _write_db(data: Dict[str, List[dict]]) -> None:
    DB_FILE.write_text(json.dumps(data, indent=2), encoding="utf-8")


def _probe_duration(path: Path) -> float:
    cmd = [
        "ffprobe",
        "-v",
        "error",
        "-show_entries",
        "format=duration",
        "-of",
        "default=noprint_wrappers=1:nokey=1",
        str(path),
    ]
    out = subprocess.check_output(cmd, text=True).strip()
    return max(0.5, float(out))


def _has_audio(path: Path) -> bool:
    cmd = [
        "ffprobe",
        "-v",
        "error",
        "-select_streams",
        "a",
        "-show_entries",
        "stream=codec_type",
        "-of",
        "csv=p=0",
        str(path),
    ]
    out = subprocess.check_output(cmd, text=True).strip()
    return bool(out)


@app.get("/")
def health():
    return {"status": "ok", "app": "MasterCut"}


@app.post("/api/upload")
async def upload_media(file: UploadFile = File(...), kind: str = Form("video")):
    ext = Path(file.filename or "clip.mp4").suffix.lower() or ".mp4"
    safe_name = f"{uuid.uuid4().hex}{ext}"
    dest = UPLOADS / safe_name
    content = await file.read()
    dest.write_bytes(content)
    duration = _probe_duration(dest)
    return {"filename": safe_name, "duration_sec": round(duration, 2), "kind": kind}


@app.get("/api/projects/{device_id}")
def list_projects(device_id: str):
    db = _read_db()
    return {"projects": db.get(device_id, [])}


@app.post("/api/projects/{device_id}")
def save_project(device_id: str, project: ProjectSchema):
    db = _read_db()
    items = [p for p in db.get(device_id, []) if p.get("id") != project.id]
    items.insert(0, project.model_dump())
    db[device_id] = items
    _write_db(db)
    return {"ok": True}


def _target_size(aspect: str, resolution: str) -> tuple[int, int]:
    short_side = 1080 if resolution in ("1080p", "4k") else 720
    if aspect == "16:9":
        return (int(short_side * 16 / 9), short_side)
    if aspect == "1:1":
        return (short_side, short_side)
    return (short_side, int(short_side * 16 / 9))


def _filter_chain(project: ProjectSchema) -> str:
    parts: List[str] = []
    c = max(0.5, min(2.0, project.contrast))
    s = max(0.0, min(2.0, project.saturation))
    b = max(-0.5, min(0.5, project.brightness))
    if project.filter_preset == "vivid":
        c = max(c, 1.15)
        s = max(s, 1.35)
    elif project.filter_preset == "bw":
        s = 0.0
    elif project.filter_preset == "warm":
        b += 0.03
        s = max(s, 1.15)
    parts.append(f"eq=brightness={b}:contrast={c}:saturation={s}")
    clean = re.sub(r"[^a-zA-Z0-9 .,!?_-]", "", project.overlay_text).strip()
    if clean:
        parts.append(
            f"drawtext=text='{clean}':fontcolor=white:fontsize=46:"
            "box=1:boxcolor=black@0.5:boxborderw=12:x=(w-text_w)/2:y=h-160"
        )
    return ",".join(parts)


def _run_render(job_id: str, project: ProjectSchema) -> None:
    try:
        JOBS[job_id] = {"status": "rendering"}
        width, height = _target_size(project.aspect_ratio, project.resolution)
        seg_files: List[Path] = []
        extra = _filter_chain(project)

        for idx, clip in enumerate(project.clips):
            src = UPLOADS / Path(clip.server_filename).name
            if not src.exists():
                raise FileNotFoundError(f"Missing clip: {src.name}")
            seg = EXPORTS / f"{job_id}_seg_{idx}.mp4"
            speed = max(0.5, min(2.0, clip.speed))
            vf = (
                f"setpts=PTS/{speed},"
                f"scale={width}:{height}:force_original_aspect_ratio=decrease,"
                f"pad={width}:{height}:(ow-iw)/2:(oh-ih)/2,format=yuv420p"
            )
            if extra:
                vf = f"{vf},{extra}"
            cmd = [
                "ffmpeg",
                "-y",
                "-ss",
                str(max(0.0, clip.start_sec)),
                "-to",
                str(max(clip.start_sec + 0.2, clip.end_sec)),
                "-i",
                str(src),
            ]
            if _has_audio(src):
                vol = 0.0 if clip.muted else max(0.0, min(2.0, clip.volume))
                cmd += [
                    "-vf",
                    vf,
                    "-filter:a",
                    f"atempo={speed},volume={vol}",
                    "-c:v",
                    "libx264",
                    "-preset",
                    "veryfast",
                    "-c:a",
                    "aac",
                    str(seg),
                ]
            else:
                cmd += [
                    "-f",
                    "lavfi",
                    "-i",
                    "anullsrc=channel_layout=stereo:sample_rate=44100",
                    "-shortest",
                    "-vf",
                    vf,
                    "-c:v",
                    "libx264",
                    "-preset",
                    "veryfast",
                    "-c:a",
                    "aac",
                    str(seg),
                ]
            subprocess.run(cmd, check=True)
            seg_files.append(seg)

        concat_list = EXPORTS / f"{job_id}_list.txt"
        concat_list.write_text(
            "\n".join(f"file '{p.resolve()}'" for p in seg_files),
            encoding="utf-8",
        )
        merged = EXPORTS / f"{job_id}_merged.mp4"
        subprocess.run(
            [
                "ffmpeg",
                "-y",
                "-f",
                "concat",
                "-safe",
                "0",
                "-i",
                str(concat_list),
                "-c",
                "copy",
                str(merged),
            ],
            check=True,
        )

        out_file = EXPORTS / f"{job_id}.mp4"
        active_audio = [
            a
            for a in project.audio_tracks
            if not a.muted and (UPLOADS / Path(a.server_filename).name).exists()
        ]
        if active_audio:
            mix_cmd = ["ffmpeg", "-y", "-i", str(merged)]
            filter_parts: List[str] = ["[0:a]volume=1.0[a0]"]
            mix_labels: List[str] = ["[a0]"]
            for i, track in enumerate(active_audio, start=1):
                track_path = UPLOADS / Path(track.server_filename).name
                mix_cmd += ["-i", str(track_path)]
                delay_ms = int(max(0.0, track.timeline_offset_sec) * 1000)
                vol = max(0.0, min(2.0, track.volume))
                filter_parts.append(
                    f"[{i}:a]adelay={delay_ms}|{delay_ms},volume={vol}[a{i}]"
                )
                mix_labels.append(f"[a{i}]")
            filter_parts.append(
                f"{''.join(mix_labels)}amix=inputs={len(mix_labels)}:duration=first[aout]"
            )
            mix_cmd += [
                "-filter_complex",
                ";".join(filter_parts),
                "-map",
                "0:v",
                "-map",
                "[aout]",
                "-c:v",
                "copy",
                "-c:a",
                "aac",
                str(out_file),
            ]
            subprocess.run(mix_cmd, check=True)
        else:
            merged.replace(out_file)

        JOBS[job_id] = {
            "status": "done",
            "output_url": f"/media/exports/{out_file.name}",
        }
    except Exception as exc:
        JOBS[job_id] = {"status": "error", "error": str(exc)}


@app.post("/api/render")
def start_render(project: ProjectSchema, tasks: BackgroundTasks):
    if not project.clips:
        raise HTTPException(status_code=400, detail="Project has no clips")
    job_id = uuid.uuid4().hex
    JOBS[job_id] = {"status": "queued"}
    tasks.add_task(_run_render, job_id, project)
    return {"job_id": job_id}


@app.get("/api/render/{job_id}")
def get_render_status(job_id: str):
    if job_id not in JOBS:
        raise HTTPException(status_code=404, detail="Job not found")
    return JOBS[job_id]
    
