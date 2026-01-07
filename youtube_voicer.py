import yt_dlp
import whisper
import asyncio
import edge_tts
import os
import sys
import shutil
import subprocess
import math
import concurrent.futures
import concurrent.futures

# Configuration
OUTPUT_DIR = "youtube_output"
DOWNLOADS_DIR = os.path.join(OUTPUT_DIR, "downloads")
TEMP_DIR = os.path.join(OUTPUT_DIR, "temp")
CHUNKS_DIR = os.path.join(OUTPUT_DIR, "chunks")
VOICE_EN = "en-US-ChristopherNeural" # Expressive storytelling voice

FFMPEG_EXE = "ffmpeg"
FFPROBE_EXE = "ffprobe"

def setup_ffmpeg():
    """Ensures ffmpeg and ffprobe are available and in PATH. Returns absolute path to ffmpeg."""
    global FFMPEG_EXE, FFPROBE_EXE
    print("Setting up dependencies (ffmpeg/ffprobe)...")
    os.makedirs(TEMP_DIR, exist_ok=True)
    os.makedirs(DOWNLOADS_DIR, exist_ok=True) # Ensure downloads dir exists
    
    # Try static-ffmpeg first
    try:
        import static_ffmpeg
        from static_ffmpeg import add_paths
        add_paths()
        
        base_bin = os.path.join(os.path.dirname(static_ffmpeg.__file__), "bin")
        if os.path.exists(base_bin):
            for sub in ["win32", "win64", "linux", "macos"]:
                sub_dir = os.path.join(base_bin, sub)
                if os.path.exists(sub_dir):
                    if sub_dir not in os.environ["PATH"]:
                        os.environ["PATH"] = sub_dir + os.pathsep + os.environ["PATH"]
                    exe = os.path.join(sub_dir, "ffmpeg.exe" if os.name == 'nt' else "ffmpeg")
                    if os.path.exists(exe):
                        FFMPEG_EXE = exe
                        FFPROBE_EXE = os.path.join(sub_dir, "ffprobe.exe" if os.name == 'nt' else "ffprobe")
                        return exe
    except Exception as e:
        print(f"static-ffmpeg setup issue: {e}")

    # Fallback to imageio-ffmpeg
    try:
        import imageio_ffmpeg
        src_path = imageio_ffmpeg.get_ffmpeg_exe()
        ffmpeg_exe = os.path.join(TEMP_DIR, "ffmpeg.exe")
        ffprobe_exe = os.path.join(TEMP_DIR, "ffprobe.exe")
        if not os.path.exists(ffmpeg_exe): shutil.copy(src_path, ffmpeg_exe)
        # Note: imageio usually only gives ffmpeg. We might lack ffprobe here.
        # But we'll trust system path if needed.
        if TEMP_DIR not in os.environ["PATH"]:
            os.environ["PATH"] = TEMP_DIR + os.pathsep + os.environ["PATH"]
        FFMPEG_EXE = ffmpeg_exe
        return ffmpeg_exe
    except Exception as e:
        print(f"Fallback ffmpeg setup issue: {e}")
        
    return FFMPEG_EXE

def run_ffmpeg(args):
    """Runs ffmpeg with captured error output."""
    cmd = [FFMPEG_EXE] + args
    try:
        subprocess.run(cmd, check=True, capture_output=True, text=True)
    except subprocess.CalledProcessError as e:
        print(f"\nFFMPEG ERROR!")
        print(f"Command: {' '.join(e.cmd)}")
        print(f"Error Output: {e.stderr}")
        raise

def get_video_id(url):
    """Extracts video ID without downloading."""
    ydl_opts = {'quiet': True}
    with yt_dlp.YoutubeDL(ydl_opts) as ydl:
        info = ydl.extract_info(url, download=False)
        return info.get('id'), info.get('title', 'video')

def download_content(url):
    """Downloads video and audio streams if not already present."""
    setup_ffmpeg()
    
    try:
        vid_id, title = get_video_id(url)
        print(f"\n[1/7] Processing: {title} ({vid_id})")
    except Exception as e:
        print(f"Failed to get video info: {e}")
        raise

    video_path = os.path.join(DOWNLOADS_DIR, f"{vid_id}_visuals.mp4")
    audio_source_path = os.path.join(DOWNLOADS_DIR, f"{vid_id}_audio_raw.m4a")

    # Check if files exist
    if os.path.exists(video_path) and os.path.exists(audio_source_path):
        print(f"    Files found in {DOWNLOADS_DIR}. Skipping download.")
        return video_path, audio_source_path, vid_id

    print(f"    Downloading content...")
    
    # 1. Download Video Only
    if not os.path.exists(video_path):
        print("    Downloading video stream...")
        video_template = os.path.join(DOWNLOADS_DIR, f"{vid_id}_visuals.%(ext)s")
        video_opts = {
            'format': 'bestvideo[ext=mp4]/best[ext=mp4]',
            'outtmpl': video_template,
            'quiet': True,
            'no_warnings': True,
        }
        with yt_dlp.YoutubeDL(video_opts) as ydl:
            ydl.download([url])
    
    # 2. Download Audio Only
    if not os.path.exists(audio_source_path):
        print("    Downloading audio stream...")
        audio_template = os.path.join(DOWNLOADS_DIR, f"{vid_id}_audio_raw.%(ext)s")
        audio_opts = {
            'format': 'bestaudio[ext=m4a]/bestaudio',
            'outtmpl': audio_template,
            'quiet': True,
            'no_warnings': True,
        }
        with yt_dlp.YoutubeDL(audio_opts) as ydl:
            ydl.download([url])
        
    if not os.path.exists(video_path) or not os.path.exists(audio_source_path):
         raise FileNotFoundError("Download incomplete.")
    
    return video_path, audio_source_path, vid_id

def convert_audio_to_mp3(source_path):
    """Converts source audio to mp3 for stable transcription."""
    print(f"[2/7] Converting audio for transcription...")
    mp3_path = os.path.join(TEMP_DIR, "input_audio.mp3")
    if os.path.exists(mp3_path): os.remove(mp3_path)
    
    run_ffmpeg(["-y", "-i", source_path, "-acodec", "libmp3lame", "-q:a", "2", mp3_path])
    return mp3_path

def transcribe_audio(audio_path):
    """Transcribes audio to text using OpenAI Whisper."""
    print(f"[3/7] Transcribing audio with Whisper...")
    model = whisper.load_model("base")
    result = model.transcribe(audio_path, fp16=False)
    text = result['text'].strip()
    
    text_output = os.path.join(OUTPUT_DIR, "transcription_en.txt")
    with open(text_output, "w", encoding="utf-8") as f:
        f.write(text)
    
    print(f"    Transcription saved to {text_output}")
    return text



async def text_to_speech(text, output_filename, voice):
    """Converts text to speech using Edge-TTS."""
    print(f"    Generating audio ({voice})...")
    output_path = os.path.join(OUTPUT_DIR, output_filename)
    communicate = edge_tts.Communicate(text, voice)
    await communicate.save(output_path)
    print(f"    Saved: {output_path}")
    return output_path

def get_video_duration(video_path):
    """Gets video duration in seconds using ffprobe."""
    cmd = [
        FFPROBE_EXE, 
        "-v", "error", 
        "-show_entries", "format=duration", 
        "-of", "default=noprint_wrappers=1:nokey=1", 
        video_path
    ]
    try:
        if not os.path.exists(FFPROBE_EXE):
             # Try assuming it's in path if variable fails
             cmd[0] = "ffprobe"
        output = subprocess.check_output(cmd).decode().strip()
        return float(output)
    except Exception:
        # Fallback if ffprobe fails/missing, return None and we won't chunk
        print("    WARNING: Could not determine video duration. Parallel processing disabled.")
        return None

def process_chunk(video_path, chunk_index, start_time, duration, output_path):
    """Process a single chunk of video."""
    # Filter Complex Logic:
    # 1. crop=750:in_h:(in_w-750)/2:0                 -> Crop center 750px [crop]
    # 2. [crop]split[fg][bg_src]                           -> Split crop into fg and bg source
    # 3. [bg_src]scale=1920:1080,boxblur=20:5[bg]         -> Stretch & Blur bg [bg]
    # 4. [bg][fg]overlay=(W-w)/2:(H-h)/2[comp]             -> Overlay fg on bg [comp]
    # 5. [comp]drawtext=text='K2X':x=10:y=10:fontsize=24:fontcolor=white[out] -> Add watermark
    
    filter_complex = (
        "crop=750:in_h:(in_w-750)/2:0,split[fg][bg_src];"
        "[bg_src]scale=1920:1080,boxblur=40:5[bg];" # Heavy blur
        "[bg][fg]overlay=(W-w)/2:(H-h)/2,"
        "drawtext=text='K2X':x=10:y=10:fontsize=24:fontcolor=white[out]"
    )
    
    cmd = [
        "-y",
        "-ss", str(start_time),
        "-t", str(duration),
        "-i", video_path,
        "-filter_complex", filter_complex,
        "-map", "[out]",
        "-c:v", "libx264",
        "-preset", "ultrafast", # Faster for chunks
        "-an", # No audio in chunks, we add it later
        output_path
    ]
    
    try:
        run_ffmpeg(cmd)
        return True
    except:
        return False

def process_video_visuals_parallel(video_path):
    """Processes video visuals in parallel using threading."""
    print(f"[5/7] Processing video visuals (Parallel + Blur + Watermark)...")
    
    os.makedirs(CHUNKS_DIR, exist_ok=True)
    
    duration = get_video_duration(video_path)
    
    # 8 logical cores assumption or max workers
    num_workers = min(8, (os.cpu_count() or 4))
    
    # If short video or no duration, just process single chunk
    if not duration or duration < 60:
        output_path = os.path.join(OUTPUT_DIR, "visuals_processed.mp4")
        process_chunk(video_path, 0, 0, duration if duration else 100000, output_path)
        return output_path
        
    chunk_duration = math.ceil(duration / num_workers)
    chunks = []
    
    with concurrent.futures.ThreadPoolExecutor(max_workers=num_workers) as executor:
        futures = []
        for i in range(num_workers):
            start = i * chunk_duration
            # Ensure we don't go past end
            if start >= duration: break
            
            # For last chunk, duration is remaining
            this_duration = chunk_duration
            
            chunk_out = os.path.join(CHUNKS_DIR, f"chunk_{i}.mp4")
            chunks.append(chunk_out)
            print(f"    Queuing chunk {i}: Start={start}s, Dur={this_duration}s")
            futures.append(executor.submit(process_chunk, video_path, i, start, this_duration, chunk_out))
            
        for future in concurrent.futures.as_completed(futures):
            future.result() # Propagate exceptions
            
    print("    Chunks processed. Concatenating...")
    
    # Create concat list
    list_path = os.path.join(CHUNKS_DIR, "files.txt")
    with open(list_path, "w") as f:
        for chunk in chunks:
            # Files are in the same directory as files.txt, so just use basename
            p = os.path.basename(chunk)
            f.write(f"file '{p}'\n")
            
    visuals_out = os.path.join(OUTPUT_DIR, "visuals_processed.mp4")
    
    run_ffmpeg([
        "-y", 
        "-f", "concat", 
        "-safe", "0", 
        "-i", list_path, 
        "-c", "copy", 
        visuals_out
    ])
    
    print(f"    Visuals ready: {visuals_out}")
    return visuals_out

def create_final_version(visuals_path, audio_path, output_filename):
    """Muxes processed visuals with new audio."""
    print(f"    Creating final version: {output_filename}")
    output_path = os.path.join(OUTPUT_DIR, output_filename)
    
    cmd = [
        "-y",
        "-i", visuals_path,
        "-i", audio_path,
        "-c:v", "copy", # Copy already processed video
        "-c:a", "copy",
        "-map", "0:v",
        "-map", "1:a",
        "-shortest",
        output_path
    ]
    run_ffmpeg(cmd)
    return output_path

def cleanup():
    """Removes temporary files and directories."""
    print(f"[7/7] Cleaning up temporary files...")
    
    paths_to_remove = [TEMP_DIR, CHUNKS_DIR]
    files_to_remove = [
        os.path.join(OUTPUT_DIR, "visuals_processed.mp4"),
        os.path.join(OUTPUT_DIR, "transcription_en.txt"),
        os.path.join(OUTPUT_DIR, "transcription_hi.txt"),
        os.path.join(OUTPUT_DIR, "audio_en.mp3"),
        os.path.join(OUTPUT_DIR, "audio_hi.mp3")
    ]
    
    for d in paths_to_remove:
        if os.path.exists(d):
            try: shutil.rmtree(d); print(f"    Removed {d}")
            except: pass
            
    for f in files_to_remove:
        if os.path.exists(f):
            try: os.remove(f); print(f"    Removed {f}")
            except: pass

async def process_one_url(url):
    try:
        # Step 1: Download (Separate Video/Audio)
        video_path, audio_source_path, vid_id = download_content(url)
        
        output_filename = f"final_video_{vid_id}.mp4"
        if os.path.exists(os.path.join(OUTPUT_DIR, output_filename)):
            print(f"Skipping {url} - {output_filename} already exists.")
            return

        # Step 2: Transcribe (Convert audio first)
        audio_path = convert_audio_to_mp3(audio_source_path)
        text_en = transcribe_audio(audio_path)
        if not text_en: return
        
        # Step 3: Generate Audio (Expressive English)
        print(f"[4/5] Generating Text-to-Speech audio...")
        path_audio_en = await text_to_speech(text_en, "audio_en.mp3", VOICE_EN)
        
        # Step 4: Process Visuals (Parallel)
        visuals_path = process_video_visuals_parallel(video_path)
        
        # Step 5: Create Final Output
        print(f"[5/5] Creating final video...")
        create_final_version(visuals_path, path_audio_en, output_filename)
        
        # Step 6: Cleanup (Keep downloads, remove temp/chunks)
        cleanup()
        
        print(f"\nCOMPLETED: {url}")
        print(f"Output: {os.path.join(OUTPUT_DIR, output_filename)}")
        
    except Exception as e:
        print(f"ERROR processing {url}: {e}")
        import traceback
        traceback.print_exc()

async def main():
    if len(sys.argv) < 2:
        print("Usage: python youtube_voicer.py <youtube_url1,youtube_url2,...>")
        return

    os.makedirs(OUTPUT_DIR, exist_ok=True)
    os.makedirs(TEMP_DIR, exist_ok=True)
    
    urls = sys.argv[1].split(',')
    print(f"Found {len(urls)} links to process.")
    
    for url in urls:
        url = url.strip()
        if url:
             await process_one_url(url)
    
    print("\nALL JOBS FINISHED.")

if __name__ == "__main__":
    asyncio.run(main())
