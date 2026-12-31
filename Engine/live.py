"""Live silent dictation. stdin is a sequence of big endian UInt32-prefixed JPEGs.
0 ends a phrase, 1 clears the session, 2 sets the movement threshold (UInt32 millionths).
3 resets for an assessment with alternative readings, 4 finishes synchronously,
5 queues a full-phrase finish.
6 formats a caption or completed dictation (UInt32 byte count and UTF-8 JSON),
7 releases the optional punctuation model, 8 warms it after re-enabling.
9 resets for one supervised take, 10 sets or clears VSR gains. Both use a
length-prefixed JSON value. Only a training take supplies a prompt.
11 resets for local PT dictation with a length-prefixed personal list and confidence policy.
The high length bit indicates a UInt64 PTS in microseconds precedes the JPEG.
Each line on stdout is a JSON event. All video and inference buffers stay in RAM.
"""
import os
import sys
import json
import struct
import time
import math
import threading
from collections import deque
from queue import Queue, Empty, Full
from pathlib import Path

os.environ["PYTORCH_ENABLE_MPS_FALLBACK"] = "1"
import cv2
import numpy as np
import torch
import flare
from fast_beam import decode
from flare.small_decoder import detokenise
from flface import FaceTracker
from flanchors import anchors
from flcrops import _transform, aligned_mouth
from punctuation import ENGLISH, PunctuationWorker

cv2.setNumThreads(2)
clock = time.monotonic
output = threading.RLock()


def emit(event, **fields):
    with output:
        print(json.dumps(dict(event=event, **fields), allow_nan=False), flush=True)


def report_error(stage):
    # A model's exception message may contain the input or decoded words.
    # Only send a fixed operation name and the exception class to stderr.
    print(f"Shiu {stage}: {type(sys.exception()).__name__}", file=sys.stderr, flush=True)


def launch(fn):
    threading.Thread(target=fn, daemon=True).start()


def frames25(frames):
    # Resample capture times, avoiding cumulative drift from dropped frames.
    ts = np.array([f[0] for f in frames])
    i = np.searchsorted((ts[1:] + ts[:-1]) / 2, np.arange(ts[0], ts[-1]+.02, .04))
    return np.stack([frames[j][1] for j in i[:490]])


MODEL_DIR = Path(os.getenv("SPEECHLESS_ASSETS", Path(__file__).resolve().parents[1] / "FLARE"))
PREVIEW_SECONDS = .76
MIN_MOTION_SECONDS = .18


def reader_reference(manifest):
    ref = np.asarray(manifest["preprocess"]["lip_reference"], dtype=np.float32)
    if (manifest.get("decoder") not in ("small", "vsr-pt") or ref.shape != (4, 2)
            or not np.isfinite(ref).all()):
        raise ValueError("Invalid reader manifest")
    return ref


def pack_settings(manifest=None):
    """The language a pack writes in and its punctuation model pair.

    The English reader's manifest predates both fields, so absent values mean
    the port's defaults. A pack may silence punctuation with an empty list.
    """
    if manifest is None:
        manifest = json.loads((MODEL_DIR / "manifest.json").read_text())
    files = manifest.get("punctuation", list(ENGLISH))
    # Only plain file names inside the pack, never a path elsewhere on disk.
    if not isinstance(files, list) or len(files) not in (0, 2) or not all(
            type(name) is str and name == Path(name).name and name.strip(". ") == name
            for name in files):
        raise ValueError("Invalid reader manifest")
    language = manifest.get("language", "en")
    if manifest.get("decoder") == "vsr-pt" and (
            language != "pt" or manifest.get("dictionary") != "dict.wrd.txt"
            or files != ["sp.model", "model.onnx"]):
        raise ValueError("Invalid Portuguese VSR manifest")
    return language, tuple(files)


class Engine:
    dictation = None

    def __init__(self):
        manifest = json.loads((MODEL_DIR / "manifest.json").read_text())
        self.reference = reader_reference(manifest)
        self.language, self.punctuation = pack_settings(manifest)
        self.is_vsr = manifest["decoder"] == "vsr-pt"
        self.assessment = False
        self.training_prompt = None
        self.gains = None
        self.model_name = "VSR-PT" if self.is_vsr else "FLARE"
        self.pending = set()
        self.text = ""
        self.live_id = None
        self.previews = Queue(maxsize=1)
        self.phrases = Queue(maxsize=3)
        self.encoding = threading.Lock()
        # A startup failure must reach the protocol before "ready". The decoder
        # stays on CPU while the face and lip streams use Metal when available.
        torch.set_num_threads(6)
        if self.is_vsr:
            import vsr_pt
            self.model = vsr_pt.load(MODEL_DIR)
        else:
            self.model = flare.load(MODEL_DIR, device="cpu")
        if torch.backends.mps.is_available():
            try:
                self.model.encoder.to("mps")
                self.model.device = "mps"
            except Exception:
                report_error("accelerated model load")
                self.model.encoder.to("cpu")
                self.model.device = "cpu"
        warm = np.zeros((25, 2, 96, 96), np.uint8)
        enc = self.encode(warm, lambda: False)
        self.decode(enc, lambda: False, beam=1)
        launch(self.preview_worker)
        launch(self.final_worker)

    @torch.inference_mode()
    def encode(self, batch, cancelled):
        # Moving devices also mutates the model. Keep it under the same lock
        # as inference so an overlapping preview cannot see half-moved layers.
        model = self.model
        with self.encoding:
            if cancelled():
                return None
            for attempt in range(2):
                try:
                    enc = model.encode(batch[:, 0], None if self.is_vsr else batch[:, 1]).cpu()
                    if not torch.isfinite(enc).all():
                        raise ArithmeticError("Invalid visual encoding")
                    gains = self.gains
                    if gains is not None and not self.training_prompt:
                        return enc * gains
                    return enc
                except Exception:
                    if attempt or model.device != "mps":
                        raise
                    report_error("accelerated visual encoding")
                    model.encoder.to("cpu")
                    model.device = "cpu"
                    if cancelled():
                        return None

    @torch.inference_mode()
    def decode(self, enc, cancelled, beam):
        if enc is None or cancelled():
            return ""
        if self.is_vsr:
            return self.model.decode(enc, cancelled, beam)
        try:
            return decode(self.model, enc, cancelled, beam=beam)
        except Exception:
            if cancelled():
                return ""
            # The same FLARE decoder can run without incremental caching.
            report_error("incremental decode")
            ids = self.model.decoder.beam_search(enc, beam=beam, max_len=min(110, enc.shape[1]//3+8))
            return detokenise(ids, self.model.symbols)

    def preview_worker(self):
        while True:
            # Do not retain a frame or draft while blocked on the next job.
            frames = enc = text = None
            key, frames = self.previews.get()
            def cancelled():
                return key != self.live_id or bool(self.pending)
            if cancelled():
                continue
            try:
                enc = self.encode(frames25(frames), cancelled)
                text = self.decode(enc, cancelled, beam=4)
                with output:
                    if not cancelled() and text and text != self.text:
                        self.text = text
                        emit("partial", id=key, text=text, model=self.model_name)
            except Exception:
                report_error("preview")

    def preview(self, key, frames):
        if self.training_prompt or (self.dictation and self.dictation.favorites):
            return
        try:
            self.previews.get_nowait()
        except Empty:
            pass
        self.previews.put_nowait((key,frames))

    def finish(self, key, frames, weak=False, quick_final=False):
        with output:
            self.live_id = None
            self.pending.add(key)
            draft, self.text = self.text, ""
            emit("pending", id=key, text=draft, model=self.model_name)
            # A provisional caption is never evidence for an accepted match.
            if self.dictation and self.dictation.guarded:
                draft = ""
            if weak or len(frames) < 5 or frames[-1][0] - frames[0][0] < .28:
                self.complete(key, "")
                return
            if not quick_final:
                try:
                    self.phrases.put_nowait((key, frames, draft))
                except Full:
                    self.complete(key, draft)
                return
        # The quick-paste client commits on "boundary". Decode the entire
        # phrase, including the tail, before the input loop sends that event.
        def cancelled():
            return key not in self.pending
        try:
            enc = self.encode(frames25(frames), cancelled)
            text, suggestion = self.final_text(enc, cancelled, beam=4)
        except Exception:
            report_error("quick finish")
            text, suggestion = "", None
        self.complete(key, text or draft, suggestion)

    @torch.inference_mode()
    def final_text(self, enc, cancelled, beam, comparisons=None):
        if not self.is_vsr or enc is None or cancelled():
            return self.decode(enc, cancelled, beam), None
        hints = self.dictation
        if hints and hints.favorites:
            return hints.match(self.model.ctc.ctc_lo(enc[0])), None
        alternatives = []
        scores = []
        options = {"quality": scores} if hints and hints.strict else {}
        text = self.model.decode(enc, cancelled, beam, alternatives=alternatives, **options)
        if hints:
            if hints.strict and (not scores or not math.isfinite(scores[0]) or scores[0] < -2.6):
                return "", None
            refined = hints.refine(text, alternatives)
            if refined != text or hints.contains_term(text):
                return refined, None
        if comparisons is not None and text:
            comparisons.extend(dict.fromkeys(candidate for candidate, _ in alternatives
                                             if candidate and candidate != text))
        try:
            from context_pt import suggest
            corrected = suggest(text, alternatives)
            return text, corrected if corrected != text else None
        except Exception:
            report_error("Portuguese context")
            return text, None

    def complete(self, key, text, suggestion=None, comparisons=None, update=None):
        with output:
            if key in self.pending:
                self.pending.remove(key)
                extra = {"suggestion": suggestion} if suggestion else {}
                if self.dictation and self.dictation.guarded and not text:
                    extra["rejected"] = True
                if self.assessment and comparisons is not None:
                    extra["alternatives"] = comparisons
                if self.training_prompt and update is not None:
                    extra["update"] = update
                emit("final", id=key, text=text, model=self.model_name, **extra)

    def reset(self, assessment=False, prompt=None, config=None):
        hints = None
        if config is not None:
            from dictation_pt import Dictation
            if not self.is_vsr or assessment or prompt:
                raise ValueError("Invalid dictation owner")
            hints = Dictation(config, self.model.symbols)
        with output:
            self.dictation = hints
            self.assessment = assessment and self.is_vsr
            self.training_prompt = prompt if self.is_vsr and not assessment else None
            self.live_id = None
            self.text = ""
            self.pending.clear()
            for queue in [self.previews,self.phrases]:
                while not queue.empty():
                    try:
                        queue.get_nowait()
                    except Empty:
                        break

    def final_worker(self):
        while True:
            frames = fallback = enc = text = suggestion = comparisons = prompt = update = None
            key, frames, fallback = self.phrases.get()
            def cancelled():
                return key not in self.pending
            if cancelled():
                continue
            try:
                prompt = self.training_prompt
                enc = self.encode(frames25(frames), cancelled)
                if prompt and enc is not None and not cancelled():
                    from personal_pt import fit_take
                    update = fit_take(self.model, enc, prompt)
                    self.complete(key, "", update=update)
                    continue
                comparisons = [] if self.assessment else None
                text, suggestion = self.final_text(enc, cancelled, beam=10, comparisons=comparisons)
                self.complete(key, text or fallback, suggestion, comparisons if text else None)
            except Exception:
                report_error("refinement")
                self.complete(key, fallback)


class Parallax:
    """Display-only motion from the tracker landmarks already used for lip reading."""
    def __init__(self):
        self.baseline = None
        self.x = self.y = self.energy = 0.
        self.last = self.seen = -1e6
        self.mouth = None

    def update(self, lm, now):
        dt = min(.1, max(.005, now-self.last))
        self.last = now
        if lm is None:
            # Ignore a single dropped detection, then return gently to centre.
            if now-self.seen > .09:
                decay = math.exp(-dt/.15)
                self.x *= decay
                self.y *= decay
                self.energy *= decay
                self.mouth = None
            return
        # The eye axis is stable even while forming wide vowels. Express nose
        # displacement in this local frame to separate head tilt from yaw.
        left, right = lm[33], lm[263]
        centre = (left+right)*.5
        dx, dy = map(float, right-left)
        span = max(1., math.hypot(dx,dy))
        nx, ny = map(float,lm[1]-centre)
        yaw = (nx*dx+ny*dy)/(span*span)
        pitch = (ny*dx-nx*dy)/(span*span)
        roll = dy/span
        pose = (float(centre[0]),float(centre[1]),span,yaw,pitch,roll)
        if self.baseline is None or now-self.seen > .70:
            self.baseline = pose
            self.calibrated = now
            self.mouth = None
        elif now-self.calibrated < .10:
            self.baseline = tuple(.72*a+.28*b for a,b in zip(self.baseline,pose))
        self.seen = now
        bx,by,scale,u,v,r = self.baseline
        # Incoming JPEGs are unmirrored, the preview and HUD are mirrored.
        # Use a fraction of the interocular distance so a small lean works
        # at any camera resolution and distance. Soft limits avoid hard stops.
        tx = -2.3*(pose[0]-bx)/scale - 1.05*(yaw-u) + .35*(roll-r)
        ty =  2.6*(pose[1]-by)/scale + .85*(pitch-v)
        for name, target in (("x",tx),("y",ty)):
            target = math.tanh(math.copysign(max(0.,abs(target)-.008),target))
            value = getattr(self,name)
            tau = .036 + .045*math.exp(-12*abs(target-value))
            setattr(self,name,value+(target-value)*(-math.expm1(-dt/tau)))

        aperture = math.dist(lm[13],lm[14])/span
        width = math.dist(lm[61],lm[291])/span
        movement = 0.
        if self.mouth is not None:
            a,w = self.mouth
            delta = max(abs(aperture-a), .55*abs(width-w))
            movement = max(0., delta-.005) / max(.023,dt)
        self.mouth = (aperture,width)
        target = math.tanh(max(0.,aperture-.018)*3.6 + movement*.54)
        tau = .025 if target > self.energy else .085
        self.energy += (target-self.energy)*(-math.expm1(-dt/tau))


class Capture:
    def __init__(self, engine, tracker):
        self.engine = engine
        self.tracker = tracker
        self.id = 0
        self.last_meter = -1
        self.ref = engine.reference
        self.threshold = .032
        self.clear()

    def clear(self, preserve_pose=False):
        if not preserve_pose:
            self.pose = Parallax()
        self.history = deque(maxlen=13)
        self.pre = deque(maxlen=22)
        self.samples = deque(maxlen=12)
        self.phrase = []
        self.last_frame = self.last_seen = self.last_motion = self.last_preview = -1e6
        self.last_meter = -1e6
        self.started = -1e6
        self.held = 0

    def finish(self, quick_final=False):
        if self.phrase:
            self.flush_tail()
            self.engine.finish(self.id, self.phrase,
                               weak=self.last_motion-self.started < MIN_MOTION_SECONDS,
                               quick_final=quick_final)
        self.clear()
        emit("face", found=False, active=False, motion=0., x=0., y=0.)

    def crop(self, frame, lm, now):
        # Produce immediate previews. Correct each crop in place when enough
        # future landmarks arrive for the centred FLARE training alignment.
        # Only 13 grayscale frames are retained, regardless of session length.
        marks=anchors(lm)
        gray=cv2.cvtColor(frame,cv2.COLOR_BGR2GRAY)
        sample=[now,self.aligned(gray,marks)]
        self.history.append((gray,marks,sample))
        n=len(self.history)
        if n>=3:
            # A completed centre frame will not change again. Near the start,
            # the reference uses a shorter, symmetric window.
            if n%2:
                i=n//2
                self.smooth(i,i)
        return sample

    def smooth(self,i,r):
        gray,marks,sample=self.history[i]
        sm=np.mean([self.history[j][1] for j in range(i-r,i+r+1)],axis=0)
        sm+=marks.mean(axis=0)-sm.mean(axis=0)
        sample[1]=self.aligned(gray,sm)

    def flush_tail(self):
        n=len(self.history)
        for i in range((n+1)//2,n-1):
            self.smooth(i,n-1-i)

    def aligned(self,y,sm):
        if self.engine.is_vsr is True:
            return aligned_mouth(y, sm, self.ref)[None]
        m = _transform(sm,self.ref)
        canvas = cv2.warpAffine(y,m,(256,256),flags=cv2.INTER_LINEAR)
        cx,cy = np.rint(np.clip(sm[3]@m[:,:2].T + m[:,2],48,208)).astype(int)
        return np.stack((canvas[cy-48:cy+48,cx-48:cx+48],
                         cv2.resize(canvas,(96,96),interpolation=cv2.INTER_AREA)))

    def set_threshold(self, millionths):
        if 18000 <= millionths <= 42000:
            self.threshold = millionths / 1_000_000

    def motion(self, lm, now):
        span = max(1.,float(np.linalg.norm(lm[33]-lm[263])))
        opening = float(np.linalg.norm(lm[13]-lm[14])) / span
        width = float(np.linalg.norm(lm[61]-lm[291])) / span
        self.samples.append((now,opening,width))
        while self.samples[0][0]<now-.19:
            self.samples.popleft()
        if len(self.samples)<3:
            return 0.
        _,op,wi = zip(*self.samples)
        return max(max(op)-min(op), .58*(max(wi)-min(wi)))

    def frame(self, frame, now):
        if now-self.last_frame>.70:
            if self.phrase:
                self.finish()
            else:
                self.clear()
        self.last_frame = now
        lm = self.tracker.detect(frame,round(now*1000))
        found = lm is not None
        self.pose.update(lm,now)
        if found:
            if now-self.last_seen>.35:
                self.samples.clear()
                self.history.clear()
            self.last_seen = now
            mag = self.motion(lm,now)
            crop = self.crop(frame,lm,now)
            if not self.phrase:
                self.pre.append(crop)
                while self.pre[0][0]<now-.48:
                    self.pre.popleft()
                self.held = self.held+1 if mag>self.threshold else 0
                if self.held>=2:
                    self.id+=1
                    self.engine.live_id=self.id
                    self.phrase=list(self.pre)
                    self.last_motion=now
                    self.started=now
                    self.last_preview=now
            else:
                self.phrase.append(crop)
                if mag>self.threshold*.75:
                    self.last_motion=now
        else:
            self.held=0
        if self.phrase:
            weak = self.last_motion-self.started < MIN_MOTION_SECONDS
            if now-self.last_seen>.45 or now-self.last_motion>(1.45 if weak else .98) or now-self.phrase[0][0]>=17.8:
                phrase=self.phrase
                while len(phrase)>10 and phrase[-1][0]>self.last_motion+.33:
                    phrase.pop()
                self.flush_tail()
                self.engine.finish(self.id,phrase,weak)
                self.clear(preserve_pose=True)
                self.last_frame = now
            # A sequence decoder can guess a word from a near-empty window.
            # Wait for sustained motion and context, then refresh twice a second.
            elif (not weak and now-self.last_preview >= .46 and len(self.phrase) >= 10
                  and self.phrase[-1][0]-self.phrase[0][0] >= PREVIEW_SECONDS):
                self.engine.preview(self.id,list(self.phrase))
                self.last_preview=now
        # Preserve the average 30 Hz cadence across uneven camera arrivals.
        if now >= self.last_meter:
            emit("face",found=found,motion=self.pose.energy,active=bool(self.phrase),
                 movement=mag if found else 0.,
                 x=self.pose.x,y=self.pose.y)
            self.last_meter=max(self.last_meter+1/30,now+.012)


def read_format_request(src, worker):
    header = src.read(4)
    if len(header) != 4:
        return False
    size, = struct.unpack(">I", header)
    if size > 1_048_576:
        return False
    raw = src.read(size)
    if len(raw) != size:
        return False
    try:
        request = json.loads(raw.decode("utf-8"))
    except (ValueError, RecursionError):
        return True
    if (isinstance(request, dict) and type(request.get("id")) is int
            and isinstance(request.get("text"), str)):
        worker.request(request["id"], request["text"])
    return True


def read_personal_value(src):
    header = src.read(4)
    if len(header) != 4:
        raise ValueError("Missing personalization size")
    size, = struct.unpack(">I", header)
    if not 1 <= size <= 32768:
        raise ValueError("Invalid personalization size")
    data = src.read(size)
    if len(data) != size:
        raise ValueError("Truncated personalization value")
    return json.loads(data)


def main():
    tracker=FaceTracker(MODEL_DIR / "landmarks.task")
    engine=Engine()
    cap=Capture(engine,tracker)
    punctuation=PunctuationWorker(emit, folder=MODEL_DIR, files=engine.punctuation,
                                  warm=os.getenv("SPEECHLESS_PUNCTUATION","1")=="1")
    emit("ready", language=engine.language)
    replay=float(os.getenv("LIVE_REPLAY_FPS","0"))
    index=0
    origin=None
    last_time=None
    src=sys.stdin.buffer
    while True:
        # Do not keep the final JPEG, decoded frame or draft while idle.
        buf = frame = None
        header=src.read(4)
        if len(header)!=4:
            break
        size,=struct.unpack(">I",header)
        timestamp=None
        if size & 0x80000000:
            size &= 0x7fffffff
            pts=src.read(8)
            if len(pts)!=8 or not 6<=size<=8_000_000:
                break
            timestamp=struct.unpack(">Q",pts)[0]*1e-6
        if size==0:
            cap.finish()
        elif size in (4,5):
            cap.finish(quick_final=size == 4)
            emit("boundary")
        elif timestamp is None and size in (1, 3, 9, 11):
            prompt = read_personal_value(src) if size == 9 else None
            if size == 9 and (not isinstance(prompt, str) or not 1 <= len(prompt) <= 160):
                raise ValueError("Invalid practice prompt")
            engine.reset(assessment=size == 3, prompt=prompt,
                         config=read_personal_value(src) if size == 11 else None)
            cap.clear()
            origin=None
            emit("reset")
            emit("face",found=False,active=False,motion=0.,x=0.,y=0.)
        elif timestamp is None and size == 10:
            from personal_pt import profile
            values = read_personal_value(src)
            engine.gains = profile(values) if engine.is_vsr else None
            values = None
        elif timestamp is None and size==2:
            raw = src.read(4)
            if len(raw) != 4:
                break
            cap.set_threshold(struct.unpack(">I", raw)[0])
        elif timestamp is None and size==6:
            if not read_format_request(src, punctuation):
                break
        elif timestamp is None and size==7:
            punctuation.unload()
        elif timestamp is None and size==8:
            punctuation.warm()
        else:
            if not 6 <= size <= 8_000_000:
                raise ValueError("Invalid camera frame")
            buf=src.read(size)
            if len(buf)!=size:
                break
            if timestamp is None:
                now=index/replay if replay else clock()
            else:
                # Anchor each source once. Processing stalls and camera frame
                # drops cannot accelerate or stretch the sampled lip sequence.
                if origin is None:
                    origin=max(clock(),(last_time or 0.)+.04)-timestamp
                now=origin+timestamp
                if last_time is not None and now<=last_time:
                    continue
            last_time=now
            index+=1
            frame=cv2.imdecode(np.frombuffer(buf,np.uint8),cv2.IMREAD_COLOR)
            if frame is not None:
                cap.frame(frame,now)
    punctuation.close()
    # Native libraries can still be in a worker during teardown. No footage or
    # state is persisted, so exit directly after flushing the protocol.
    os._exit(0)


if __name__=="__main__":
    try:
        main()
    except BrokenPipeError:
        os._exit(0)
    except Exception:
        report_error("reader")
        emit("error", text="O leitor local parou. Verifique os modelos e reinicie o Shiu.")
        os._exit(1)
