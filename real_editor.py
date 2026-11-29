"""Local Cutroom server. Run on the computer sharing Wi-Fi with the iPhone."""
import json, os, re, subprocess, uuid
from pathlib import Path
from http.server import ThreadingHTTPServer, SimpleHTTPRequestHandler
from urllib.parse import urlparse

ROOT = Path(__file__).resolve().parent
DATA = ROOT / '.cutroom-media'
DATA.mkdir(exist_ok=True)
MODEL = None
ASSET_ROUTE = re.compile(r'/assets/(edit|review|story|pacing|compare)(-active)?\.svg')

def run(*args):
    return subprocess.run(args, check=True, capture_output=True, text=True).stdout

def analyze(path):
    global MODEL
    from faster_whisper import WhisperModel
    import numpy as np
    if MODEL is None: MODEL = WhisperModel(os.getenv('CUTROOM_MODEL', 'tiny.en'), device='cpu', compute_type='int8')
    # Decode explicitly with FFmpeg, avoiding PyAV version-dependent file APIs.
    audio=subprocess.run(['ffmpeg','-v','error','-i',str(path),'-vn','-ac','1','-ar','16000','-f','f32le','-'],check=True,capture_output=True).stdout
    segments, _ = MODEL.transcribe(np.frombuffer(audio,dtype=np.float32), word_timestamps=True, vad_filter=True)
    return [{'start': s.start, 'end': s.end, 'text': s.text.strip(), 'words': [{'start': w.start, 'end': w.end, 'text': w.word.strip()} for w in s.words or []]} for s in segments]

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
    filters=[]; labels=[]
    for i, clip in enumerate(clips):
        a,b=map(float,clip)
        if not 0<=a<b<=length+.05: raise ValueError('Invalid clip bounds.')
        filters.append(f'[0:v]trim=start={a}:end={b},setpts=PTS-STARTPTS[v{i}]')
        if has_audio: filters.append(f'[0:a]atrim=start={a}:end={b},asetpts=PTS-STARTPTS[a{i}]')
        labels.append(f'[v{i}]'+(f'[a{i}]' if has_audio else ''))
    filters.append(''.join(labels)+f'concat=n={len(clips)}:v=1:a={int(has_audio)}[v]'+('[a]' if has_audio else ''))
    cmd=['ffmpeg','-y','-i',str(source),'-filter_complex_threads','1','-filter_complex',';'.join(filters),'-map','[v]']
    if has_audio: cmd+=['-map','[a]','-c:a','aac']
    run(*cmd,'-c:v','libx264','-preset','veryfast','-pix_fmt','yuv420p','-movflags','+faststart',str(output))

class Handler(SimpleHTTPRequestHandler):
    def __init__(self,*args,**kw): super().__init__(*args,directory=str(ROOT),**kw)
    def json(self,data,status=200):
        body=json.dumps(data).encode(); self.send_response(status); self.send_header('Content-Type','application/json'); self.send_header('Content-Length',str(len(body))); self.end_headers(); self.wfile.write(body)
    def do_GET(self):
        route=urlparse(self.path).path
        if route=='/': self.path='/editor.html'
        elif route.startswith('/media/'):
            name=route.split('/')[-1]
            if not re.fullmatch(r'[a-f0-9]{32}(?:-edited-[a-f0-9]{32})?\.mp4',name): return self.send_error(404)
            return self.media(DATA/name)
        elif not ASSET_ROUTE.fullmatch(route) and route not in ['/editor.html','/src/real-editor.js','/src/edit-model.js','/src/style.css','/manifest.webmanifest','/icon.svg']:
            return self.send_error(404)
        return super().do_GET()
    def do_HEAD(self):
        route=urlparse(self.path).path
        if route.startswith('/media/'):
            name=route.split('/')[-1]
            if not re.fullmatch(r'[a-f0-9]{32}(?:-edited-[a-f0-9]{32})?\.mp4',name): return self.send_error(404)
            return self.media(DATA/name)
        if route=='/': self.path='/editor.html'
        elif not ASSET_ROUTE.fullmatch(route) and route not in ['/editor.html','/src/real-editor.js','/src/edit-model.js','/src/style.css','/manifest.webmanifest','/icon.svg']: return self.send_error(404)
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
                try: run('ffmpeg','-y','-i',str(raw),'-map','0:v:0','-map','0:a:0?','-c:v','libx264','-preset','veryfast','-pix_fmt','yuv420p','-c:a','aac','-movflags','+faststart',str(source))
                finally: raw.unlink(missing_ok=True)
                info=probe(source); duration=float(info['format']['duration']); warning=None
                try: segments=analyze(source)
                except Exception as e: segments=[]; warning='Automatic transcription unavailable. Install faster-whisper and download the model; manual timestamped editing is available.'
                return self.json({'id':key,'duration':duration,'segments':segments,'silences':detect_silences(source,duration),'warning':warning})
            if self.path=='/api/render':
                data=json.loads(self.rfile.read(int(self.headers['Content-Length'])))
                key=data['id']
                if not re.fullmatch(r'[a-f0-9]{32}',key): raise ValueError('Invalid project.')
                name=key+'-edited-'+uuid.uuid4().hex+'.mp4'; render(DATA/(key+'.mp4'),DATA/name,data['clips']); return self.json({'url':'/media/'+name})
            return self.json({'error':'Unknown route'},404)
        except Exception as e:
            print(type(e).__name__, str(e)[:500]); return self.json({'error':'Unable to process video. Check server console and file format.'},400)

if __name__=='__main__':
    print('Cutroom: http://localhost:8000 (use computer LAN IP on iPhone)')
    ThreadingHTTPServer(('0.0.0.0',8000),Handler).serve_forever()
