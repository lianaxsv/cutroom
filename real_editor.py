"""Local Cutroom server. Run on the computer sharing Wi-Fi with the iPhone."""
import json, os, re, subprocess, uuid, threading, traceback, math, tempfile
from pathlib import Path
from http.server import ThreadingHTTPServer, SimpleHTTPRequestHandler
from urllib.parse import urlparse

ROOT = Path(__file__).resolve().parent
DATA = ROOT / '.cutroom-media'
DATA.mkdir(exist_ok=True)
MODEL = None
MODEL_LOCK = threading.Lock()
JOBS = {}
ASSET_ROUTE = re.compile(r'/assets/(v2-[a-z-]+|(edit|review|story|pacing|compare)(-active)?|brand-cut|back|film|next|check|play|review-cut)\.svg')

def run(*args):
    return subprocess.run(args, check=True, capture_output=True, text=True).stdout

def analyze(path):
    global MODEL
    from faster_whisper import WhisperModel
    import numpy as np
    with MODEL_LOCK:
        if MODEL is None: MODEL = WhisperModel(os.getenv('CUTROOM_MODEL', 'tiny.en'), device='cpu', compute_type='int8', cpu_threads=min(4,os.cpu_count() or 2))
    # Decode explicitly with FFmpeg, avoiding PyAV version-dependent file APIs.
    audio=subprocess.run(['ffmpeg','-v','error','-i',str(path),'-vn','-ac','1','-ar','16000','-f','f32le','-'],check=True,capture_output=True).stdout
    samples=np.frombuffer(audio,dtype=np.float32)
    if not len(samples): raise ValueError('No audio samples in this video.')
    if np.max(np.abs(samples))<.002: raise ValueError('The audio is effectively silent. Choose a video with audible speech.')
    for vad in (True,False):
        segments, _ = MODEL.transcribe(samples, word_timestamps=True, vad_filter=vad, beam_size=3, language='en', condition_on_previous_text=False, initial_prompt='A verbatim transcription of natural conversation, including spoken hesitations and repeated words.')
        result=[{'start': float(s.start), 'end': float(s.end), 'text': s.text.strip(), 'words': [{'start': float(w.start), 'end': float(w.end), 'text': w.word.strip()} for w in s.words or []]} for s in segments if s.text.strip()]
        if result: return result
    raise ValueError('No speech could be recognized. Try a recording with clearer speech.')

def import_job(key, raw=None):
    try:
        source=DATA/(key+'.mp4')
        if raw:
            JOBS[key]={'stage':'Preparing video for Safari','progress':25}
            info=probe(raw); video=next(x for x in info['streams'] if x['codec_type']=='video')
            # Normalize variable-frame-rate and discontinuous phone timestamps into a continuous Safari-friendly source.
            run('ffmpeg','-y','-fflags','+genpts','-i',str(raw),'-map','0:v:0','-map','0:a:0?','-vf','fps=30','-c:v','libx264','-preset','ultrafast','-pix_fmt','yuv420p','-af','aresample=async=1:first_pts=0','-c:a','aac','-movflags','+faststart',str(source))
        info=probe(source); duration=float(info['format']['duration']); v=next(x for x in info['streams'] if x['codec_type']=='video')
        JOBS[key]={'stage':'Transcribing speech','progress':50,'id':key,'duration':duration}
        warning=None
        try:
            if not any(x['codec_type']=='audio' for x in info['streams']): raise ValueError('This video has no audio track.')
            segments=analyze(source)
        except Exception as exc:
            traceback.print_exc(); segments=[]; warning=f'{type(exc).__name__}: {str(exc)[:350]}'
        JOBS[key]={'stage':'Finding pauses and retakes','progress':90,'id':key,'duration':duration}
        JOBS[key]={'stage':'Complete','progress':100,'id':key,'duration':duration,'width':v.get('width'),'height':v.get('height'),'segments':segments,'silences':detect_silences(source,duration),'warning':warning}
    except Exception as exc:
        traceback.print_exc(); JOBS[key]={'stage':'Failed','error':str(exc)[:350]}
    finally:
        if raw: raw.unlink(missing_ok=True)

def probe(path):
    return json.loads(run('ffprobe','-v','error','-show_streams','-show_format','-of','json',str(path)))

def detect_silences(path, duration):
    result=subprocess.run(['ffmpeg','-hide_banner','-i',str(path),'-af','silencedetect=noise=-35dB:d=0.35','-vn','-f','null','-'],capture_output=True,text=True)
    start=None; found=[]
    for match in re.finditer(r'silence_(start|end):\s*([\d.]+)',result.stderr):
        kind,value=match.groups(); value=float(value)
        if kind=='start': start=value
        elif start is not None:
            found.append([start,min(value,duration)]); start=None
    if start is not None and duration>start: found.append([start,duration])
    return found

def render(source, output, clips):
    info = probe(source)
    length = float(info['format']['duration'])
    has_audio = any(s['codec_type']=='audio' for s in info['streams'])
    if not clips or len(clips)>500: raise ValueError('Choose at least one and at most 500 clips.')
    # Process each interval separately. A single multi-branch filter graph buffers
    # frames for every later interval, which can exhaust memory on real recordings.
    intervals=[]
    for clip in clips:
        if len(clip) not in (2,3): raise ValueError('Invalid clip format.')
        a,b=map(float,clip[:2]); rate=float(clip[2]) if len(clip)==3 else 1.0
        if not all(math.isfinite(x) for x in (a,b,rate)) or not 0<=a<b<=length+.05 or not .5<=rate<=2: raise ValueError('Invalid clip bounds or speed.')
        intervals.append((a,b,rate))
    with tempfile.TemporaryDirectory(prefix='cutroom-render-') as folder:
        folder=Path(folder); manifest=[]
        for i,(a,b,rate) in enumerate(intervals):
            duration=(b-a)/rate
            # Sub-frame intervals cannot contribute a visible frame. The model
            # also excludes them to keep the displayed and actual durations aligned.
            if duration<1/30: continue
            part=folder/f'part-{i}.mkv'
            cmd=['ffmpeg','-y','-ss',str(a),'-i',str(source),'-map','0:v:0','-vf',f'trim=duration={b-a},setpts=(PTS-STARTPTS)/{rate},fps=30,tpad=stop_mode=clone:stop_duration=0.07','-c:v','libx264','-preset','ultrafast','-threads','4','-pix_fmt','yuv420p']
            if has_audio:
                # PCM intermediates avoid AAC encoder delay at each cut boundary.
                cmd+=['-map','0:a:0','-af',f'atrim=duration={b-a},asetpts=PTS-STARTPTS,atempo={rate},apad,atrim=duration={duration},asetpts=PTS-STARTPTS','-c:a','pcm_s16le']
            run(*cmd,'-t',str(duration),str(part))
            manifest.append(f"file '{part.name}'\nduration {duration:.9f}\n")
        if not manifest: raise ValueError('No visible footage remains after cuts.')
        listing=folder/'concat.txt'; listing.write_text(''.join(manifest))
        cmd=['ffmpeg','-y','-f','concat','-safe','0','-i',str(listing),'-c:v','copy']
        if has_audio: cmd+=['-c:a','aac']
        run(*cmd,'-movflags','+faststart',str(output))

class Handler(SimpleHTTPRequestHandler):
    def __init__(self,*args,**kw): super().__init__(*args,directory=str(ROOT),**kw)
    def json(self,data,status=200):
        body=json.dumps(data).encode(); self.send_response(status); self.send_header('Content-Type','application/json'); self.send_header('Content-Length',str(len(body))); self.end_headers(); self.wfile.write(body)
    def do_GET(self):
        route=urlparse(self.path).path
        if route.startswith('/api/job/'):
            key=route.rsplit('/',1)[-1]; return self.json(JOBS.get(key,{'error':'Job not found'}),200 if key in JOBS else 404)
        if route.startswith('/thumb/'):
            match=re.fullmatch(r'/thumb/([a-f0-9]{32})/(\d{1,9})\.jpg',route)
            if not match: return self.send_error(404)
            key,ms=match.groups(); src=DATA/(key+'.mp4'); name=DATA/f'{key}-{ms}.jpg'
            if not src.is_file(): return self.send_error(404)
            try:
                if not name.is_file():
                    run('ffmpeg','-y','-ss',str(int(ms)/1000),'-i',str(src),'-frames:v','1','-vf','scale=360:-2','-q:v','4',str(name))
                if not name.is_file(): return self.send_error(404)
                body=name.read_bytes(); self.send_response(200); self.send_header('Content-Type','image/jpeg'); self.send_header('Content-Length',str(len(body))); self.end_headers(); self.wfile.write(body); return
            except Exception: return self.send_error(404)
        if route=='/apple-touch-icon.png':
            self.path='/ios/Cutroom/Assets.xcassets/AppIcon.appiconset/icon-1024.png'
            return super().do_GET()
        if route=='/': self.path='/editor.html'
        elif route.startswith('/media/'):
            name=route.split('/')[-1]
            if not re.fullmatch(r'[a-f0-9]{32}(?:-edited-[a-f0-9]{32})?\.mp4',name): return self.send_error(404)
            return self.media(DATA/name)
        elif not ASSET_ROUTE.fullmatch(route) and route not in ['/editor.html','/src/real-editor.js','/src/edit-model.js','/src/style.css','/src/real-style.css','/src/fonts.css','/src/design-v2.css','/manifest.webmanifest','/icon.svg']:
            return self.send_error(404)
        return super().do_GET()
    def do_HEAD(self):
        route=urlparse(self.path).path
        if route.startswith('/media/'):
            name=route.split('/')[-1]
            if not re.fullmatch(r'[a-f0-9]{32}(?:-edited-[a-f0-9]{32})?\.mp4',name): return self.send_error(404)
            return self.media(DATA/name)
        if route=='/apple-touch-icon.png':
            self.path='/ios/Cutroom/Assets.xcassets/AppIcon.appiconset/icon-1024.png'
            return super().do_HEAD()
        if route=='/': self.path='/editor.html'
        elif not ASSET_ROUTE.fullmatch(route) and route not in ['/editor.html','/src/real-editor.js','/src/edit-model.js','/src/style.css','/src/real-style.css','/src/fonts.css','/src/design-v2.css','/manifest.webmanifest','/icon.svg']: return self.send_error(404)
        return super().do_HEAD()
    def media(self,path):
        if not path.is_file(): return self.send_error(404)
        size=path.stat().st_size; start=0; end=size-1; status=200
        header=self.headers.get('Range')
        if header:
            match=re.fullmatch(r'bytes=(\d*)-(\d*)',header)
            if not match or not any(match.groups()): return self.send_error(416)
            a,b=match.groups()
            if a: start=int(a); end=min(end,int(b)) if b else end
            else: start=max(0,size-int(b))
            if start>end or start>=size: return self.send_error(416)
            status=206
        self.send_response(status); self.send_header('Content-Type','video/mp4'); self.send_header('Accept-Ranges','bytes'); self.send_header('Content-Length',str(end-start+1))
        if status==206: self.send_header('Content-Range',f'bytes {start}-{end}/{size}')
        self.end_headers()
        if self.command=='HEAD': return
        with path.open('rb') as f:
            f.seek(start); remaining=end-start+1
            while remaining:
                chunk=f.read(min(remaining,1024*1024))
                if not chunk: break
                try: self.wfile.write(chunk)
                except (BrokenPipeError,ConnectionResetError): break
                remaining-=len(chunk)
    def do_POST(self):
        try:
            if self.path=='/api/import':
                n=int(self.headers.get('Content-Length',0))
                if not 0<n<=500*1024*1024: return self.json({'error':'Video must be under 500 MB.'},400)
                key=uuid.uuid4().hex; source=DATA/(key+'.mp4'); raw=DATA/(key+'.upload')
                with raw.open('wb') as f:
                    while n:
                        chunk=self.rfile.read(min(n,1024*1024))
                        if not chunk: raise ValueError('Incomplete upload.')
                        f.write(chunk); n-=len(chunk)
                JOBS[key]={'stage':'Queued','progress':10}
                threading.Thread(target=import_job,args=(key,raw),daemon=True).start()
                return self.json({'job':key},202)
            if self.path=='/api/retranscribe':
                data=json.loads(self.rfile.read(int(self.headers['Content-Length'])))
                key=data.get('id','')
                if not re.fullmatch(r'[a-f0-9]{32}',key) or not (DATA/(key+'.mp4')).is_file(): return self.json({'error':'Original not found; re-import the video.'},404)
                JOBS[key]={'stage':'Queued','progress':10}
                threading.Thread(target=import_job,args=(key,),daemon=True).start()
                return self.json({'job':key},202)
            if self.path=='/api/render':
                data=json.loads(self.rfile.read(int(self.headers['Content-Length'])))
                key=data['id']
                if not re.fullmatch(r'[a-f0-9]{32}',key): raise ValueError('Invalid project.')
                name=key+'-edited-'+uuid.uuid4().hex+'.mp4'; render(DATA/(key+'.mp4'),DATA/name,data['clips']); return self.json({'url':'/media/'+name})
            return self.json({'error':'Unknown route'},404)
        except Exception as e:
            print(type(e).__name__, str(e)[:500]); return self.json({'error':'Unable to process video. Check server console and file format.'},400)

if __name__=='__main__':
    import sys
    if '--check' in sys.argv:
        run('ffmpeg','-version'); run('ffprobe','-version')
        from faster_whisper import WhisperModel
        print('Loading speech model. This may download files on first run...',flush=True)
        WhisperModel(os.getenv('CUTROOM_MODEL','tiny.en'),device='cpu',compute_type='int8')
        print('FFmpeg and Whisper are ready.',flush=True)
        sys.exit(0)
    print('Cutroom: http://localhost:8000 (use computer LAN IP on iPhone)')
    ThreadingHTTPServer(('0.0.0.0',8000),Handler).serve_forever()
