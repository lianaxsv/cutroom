import sys, unittest, tempfile, subprocess, os
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from real_editor import render, probe, analyze, detect_silences, import_job, JOBS
from unittest.mock import patch

class RenderTest(unittest.TestCase):
    def test_many_short_intervals_render_without_buffering_entire_source(self):
        with tempfile.TemporaryDirectory() as d:
            source=Path(d)/'source.mp4'; output=Path(d)/'many.mp4'
            subprocess.run(['ffmpeg','-y','-f','lavfi','-i','testsrc2=size=160x240:rate=30:duration=8','-f','lavfi','-i','sine=frequency=440:duration=8','-c:v','libx264','-c:a','aac','-shortest',str(source)],check=True,capture_output=True)
            clips=[[i*.3,i*.3+.2,1] for i in reversed(range(24))]
            render(source,output,clips); info=probe(output)
            self.assertAlmostEqual(float(info['format']['duration']),4.8,delta=.25)
            for stream in info['streams']: self.assertAlmostEqual(float(stream['duration']),4.8,delta=.25)
            subprocess.run(['ffmpeg','-v','error','-i',str(output),'-f','null','-'],check=True,capture_output=True)
    def test_mixed_speed_audio_and_video(self):
        with tempfile.TemporaryDirectory() as d:
            source=Path(d)/'source.mp4'; output=Path(d)/'mixed.mp4'
            subprocess.run(['ffmpeg','-y','-f','lavfi','-i','testsrc2=size=160x240:rate=30:duration=4','-f','lavfi','-i','sine=frequency=440:duration=4','-c:v','libx264','-c:a','aac','-shortest',str(source)],check=True,capture_output=True)
            render(source,output,[[2,4,.5],[0,2,2]])
            info=probe(output)
            self.assertAlmostEqual(float(info['format']['duration']),5,delta=.15)
            for stream in info['streams']: self.assertAlmostEqual(float(stream['duration']),5,delta=.15)
            subprocess.run(['ffmpeg','-v','error','-i',str(output),'-f','null','-'],check=True,capture_output=True)
    def test_transcription_failure_can_be_retried(self):
        with tempfile.TemporaryDirectory() as d:
            source=Path(d)/'test.mp4'; key='a'*32
            subprocess.run(['ffmpeg','-y','-f','lavfi','-i','testsrc2=size=160x240:rate=15:duration=2','-f','lavfi','-i','sine=frequency=440:duration=2','-c:v','libx264','-c:a','aac','-shortest',str(source)],check=True,capture_output=True)
            source.rename(Path(d)/(key+'.mp4'))
            with patch('real_editor.DATA',Path(d)), patch('real_editor.analyze',side_effect=RuntimeError('speech backend unavailable')):
                import_job(key)
                self.assertEqual(JOBS[key]['progress'],100)
                self.assertIn('speech backend unavailable',JOBS[key]['warning'])
            with patch('real_editor.DATA',Path(d)), patch('real_editor.analyze',return_value=[{'start':0,'end':1,'text':'Hello','words':[]}]):
                import_job(key)
                self.assertIsNone(JOBS[key]['warning'])
                self.assertEqual(JOBS[key]['segments'][0]['text'],'Hello')
    @unittest.skipUnless(os.getenv('CUTROOM_TEST_SPEECH'),'requires downloaded Whisper model and FFmpeg flite filter')
    def test_real_speech_transcription(self):
        with tempfile.TemporaryDirectory() as d:
            source=Path(d)/'speech.mp4'
            subprocess.run(['ffmpeg','-y','-f','lavfi','-i','testsrc2=size=160x240:rate=30','-f','lavfi','-i','flite=text=Hello this is a video editor test. I like coffee and tea.','-c:v','libx264','-c:a','aac','-shortest',str(source)],check=True,capture_output=True)
            segments=analyze(source)
            self.assertTrue(segments)
            words=[w for s in segments for w in s['words']]
            self.assertTrue(words)
            self.assertTrue(all(0<=w['start']<=w['end'] for w in words))
    def test_acoustic_pause(self):
        with tempfile.TemporaryDirectory() as d:
            source=Path(d)/'silence.wav'
            subprocess.run(['ffmpeg','-y','-f','lavfi','-i','sine=frequency=440:duration=1','-f','lavfi','-i','anullsrc=r=44100:cl=mono:d=1','-filter_complex','[0:a][1:a]concat=n=2:v=0:a=1',str(source)],check=True,capture_output=True)
            pauses=detect_silences(source,2)
            self.assertAlmostEqual(pauses[0][0],1,delta=.05)
            self.assertAlmostEqual(pauses[0][1],2,delta=.05)
    def test_reordered_clips_with_audio(self):
        with tempfile.TemporaryDirectory() as d:
            source=Path(d)/'source.mp4'; output=Path(d)/'edited.mp4'
            subprocess.run(['ffmpeg','-y','-f','lavfi','-i','testsrc2=size=160x240:rate=30:duration=4','-f','lavfi','-i','sine=frequency=440:duration=4','-c:v','libx264','-c:a','aac','-shortest',str(source)],check=True,capture_output=True)
            render(source,output,[[2,3],[0,.5]])
            info=probe(output)
            self.assertAlmostEqual(float(info['format']['duration']),1.5,delta=.1)
            self.assertEqual({s['codec_type'] for s in info['streams']},{'audio','video'})
            for stream in info['streams']: self.assertAlmostEqual(float(stream['duration']),1.5,delta=.1)
            subprocess.run(['ffmpeg','-v','error','-i',str(output),'-f','null','-'],check=True,capture_output=True)
if __name__=='__main__': unittest.main()
