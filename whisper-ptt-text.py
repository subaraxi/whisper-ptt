#!/usr/bin/env python3
"""Helper for whisper-ptt.sh.

  whisper-ptt-text.py level FILE.wav     exit 0 = has sound, 3 = too short, 4 = silent
  whisper-ptt-text.py clean [DB] < JSON|text  print the cleaned text (DB: loudest level)
  whisper-ptt-text.py lang  < JSON       print the language the server used
  whisper-ptt-text.py best  < JSON       print the most likely of en, fr, ar
"""
import array
import json
import math
import re
import sys

LANGS = ("en", "fr", "ar")
NAMES = {"english": "en", "french": "fr", "arabic": "ar"}  # the server answers with full names
MIN_SECONDS = 0.35
MIN_LEVEL_DB = -58.0  # loudest 50 ms window; below this nobody spoke

# Whole tags like [BLANK_AUDIO], [Music], [موسيقى]. Nobody dictates square brackets.
SQUARE = re.compile(r"\[[^\[\]]{0,60}\]")
NOISE = (r"blank[_ ]audio|music(?: playing)?|musique|applause|applaudissements|laughter|laughs|rires?|"
         r"silence|inaudible|noise|bruit|coughs?|coughing|toux|sighs?|soupirs?|clears throat|"
         r"موسيقى|تصفيق|ضحك|صمت")
ROUND = re.compile(rf"[(*]+\s*(?:{NOISE})\s*[)*]+", re.I)
NOTES = re.compile(r"[♪♫♩♬]+")

# Subtitle credits that Whisper invents. Removed only when they are the whole text.
CREDITS = re.compile(
    r"^(?:(?:thanks|thank you)(?: so much| very much)? for watching.*"
    r"|(?:please )?(?:like and )?subscribe(?: to (?:my|the|our) channel)?"
    r"|sous-titr(?:es|age).*(?:amara|radio-canada|st'? ?501|soustitreur).*"
    r"|merci d'avoir regardé.*"
    r"|subtitles by .*"
    r"|ترجمة نانسي قنقر"
    r"|اشتركوا في القناة.*)$", re.I)
# Real words that Whisper also invents from faint noise: removed only if the recording was very
# quiet (noise at -55 dB became "Thank you.") or if it doubts there was speech.
QUIET_DB = -48.0
DOUBTFUL = {"you", "thank you", "thanks", "bye", "merci", "شكرا", "شكرا لكم"}


def clean(text, no_speech=0.0, loudest=0.0):
    text = NOTES.sub(" ", ROUND.sub(" ", SQUARE.sub(" ", text)))
    text = re.sub(r"\s+", " ", text).strip()
    bare = text.strip(" .!?…،؟,-")
    if not bare or CREDITS.match(bare):
        return ""
    if (no_speech > 0.6 or loudest < QUIET_DB) and bare.lower() in DOUBTFUL:
        return ""
    return text


def level(path):
    with open(path, "rb") as f:
        data = f.read()
    at = data.find(b"data")
    pcm = data[at + 8:] if at > 0 else b""
    pcm = pcm[:len(pcm) // 2 * 2]
    samples = array.array("h", pcm)
    seconds = len(samples) / 16000
    best = 0.0
    for i in range(0, len(samples) - 799, 800):
        window = samples[i:i + 800]
        mean = sum(window) / 800
        best = max(best, sum((s - mean) ** 2 for s in window) / 800)
    db = 10 * math.log10(best / 32768 ** 2) if best else -120.0
    print(f"{seconds:.1f}s, loudest {db:.0f} dB")
    if seconds < MIN_SECONDS:
        return 3
    return 4 if db < MIN_LEVEL_DB else 0


def main():
    mode = sys.argv[1]
    loudest = float(sys.argv[2]) if mode == "clean" and len(sys.argv) > 2 else 0.0
    if mode == "level":
        return level(sys.argv[2])
    raw = sys.stdin.buffer.read().decode("utf-8", "replace")
    try:
        reply = json.loads(raw)
    except ValueError:
        reply = None
    if mode == "clean":
        if isinstance(reply, dict):
            if "text" not in reply:
                print(f"server reply has no text: {raw[:200]}", file=sys.stderr)
                return 1
            segments = reply.get("segments", [])
            # Join the pieces as they are: "text" has a newline between them, even inside a word.
            text = "".join(s["text"] for s in segments) or reply["text"]
            sys.stdout.write(clean(text, min((s.get("no_speech_prob", 0) for s in segments), default=0), loudest))
        else:
            sys.stdout.write(clean(raw, 0, loudest))
    elif mode == "lang":
        print(NAMES.get(reply["language"], reply["language"]))
    elif mode == "best":
        probs = reply.get("language_probabilities", {})
        print(max(LANGS, key=lambda l: probs.get(l, 0)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
