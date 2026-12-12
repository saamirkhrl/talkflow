# Roblox-style story shorts, made start to finish by Claude

(Free prompt from talkflow.live/prompt. Paste all of it into Claude Code.)

You are going to turn this computer into a small video studio, then make a 40-50 second vertical Roblox-style story short: blocky R6-style characters in a colourful town, a narrator, one-word captions, sound effects and fast cuts, 1080x1920 at 30 fps. Everything is built from code in Blender. No Roblox assets, no AI video, no paid tools: the only subscription is Claude.

Work through the parts in order. Keep your messages to me short and plain. Post a one-line status after each step so I can follow along.

## Part 0: check where you are

- You need to run commands and write files (Claude Code). If you are in a plain chat that cannot run commands, stop and tell me: "This prompt needs Claude Code. Install it from claude.com/claude-code, open it in an empty folder, and paste the prompt again."
- Check the operating system, CPU, GPU, RAM and free disk space. You need about 15 GB free. An Apple Silicon Mac with 16 GB or more, or a Windows or Linux PC with a dedicated graphics card, works well. Anything slower still works, just slower: say so, with your estimate, and keep going.
- Work in a folder called `roblox-studio/` inside the current folder. If it already exists, read `roblox-studio/STATUS.md` and continue from where it stopped. If the kit is already built and tested, skip straight to Part 4.
- Keep `STATUS.md` up to date as you go (what is installed and where, what is built, what is tested, the last video made), so a new session can pick up the work.

## Part 1: install the tools (ask me once)

Find out what is already installed. List what is missing in one message, ask "OK to install these?" once, then install everything and report the versions. Skip anything already present at a working version. Use the platform's normal installer (Homebrew on a Mac, winget on Windows, the package manager on Linux).

1. **Blender** 4.2 or newer (5.x is fine). Write the path to its executable into `STATUS.md`. Every render runs headless: `blender -b --factory-startup --python <script.py> -- <args>`.
2. **ffmpeg** (with ffprobe).
3. **Python 3.11 or 3.12** in a venv at `roblox-studio/.venv`, with numpy, scipy, Pillow, soundfile, faster-whisper and kokoro. Kokoro (the free voice, Apache 2.0) also needs espeak-ng installed on the system.
4. **The Montserrat font** (SIL Open Font License) from Google Fonts, into `roblox-studio/fonts/`. Captions use the ExtraBold weight (800).
5. **Sound effects:** CC0 packs from kenney.nl (for example "Impact Sounds", "Interface Sounds" and "RPG Audio"), into `roblox-studio/sfx/`. Check that each pack's page says CC0. Anything the packs lack (sub drops, risers, drones, chimes, a soft piano bed, comedy boings) you synthesize in numpy. Never take music or sound from other people's videos: it gets claimed or muted.
6. **The Blender MCP**, so you can look at a scene live while building it (Blender Lab's official server, https://www.blender.org/lab/mcp-server/):
   - In Blender: Preferences > Get Extensions > Repositories, add `https://lab.blender.org/`, then install and enable the MCP add-on.
   - Turn on Preferences > System > Network > Allow Online Access. Without it the add-on silently refuses to open its socket on port 9876. Headless way to set it: `blender -b --python-expr "import bpy; bpy.context.preferences.system.use_online_access = True; bpy.ops.wm.save_userpref()"`.
   - The server for Claude: install `uv`, then `uv venv ~/.local/share/blender-mcp/.venv`, then `uv pip install --python <that venv's python> "git+https://projects.blender.org/lab/blender_mcp.git#subdirectory=mcp"`, then `claude mcp add --scope user blender -- <that venv's blender-mcp executable>`, then `claude mcp list`.
   - The new tools appear after Claude Code restarts. Do not wait for that: renders never need the MCP. Tell me in one line that it is ready for the next session, and keep going.

**The voice.** By default the narrator is Kokoro, which runs free on this computer. If I tell you I have an ElevenLabs key, use ElevenLabs instead (model eleven_multilingual_v2, all lines in one request so the read flows). I set the key myself as the environment variable `ELEVENLABS_API_KEY`. Never ask me to paste a key into the chat, and never print it.

## Part 2: build the kit (once, then reused for every video)

All code lives in `roblox-studio/kit/`. A video is only data: `roblox-studio/stories/<slug>/story.json` (cast, script lines, sets, shots, events, sound cues). The kit reads that file and does everything else. Write small tests for the timing, caption and mixing maths as you go.

Suggested files: `faces.py`, `rig.py`, `sets.py`, `build.py` (Blender modes: `stills`, `full`, `qa`), `voice.py`, `timing.py`, `captions.py`, `sound.py`, `mix.py`, `grade.py`, `encode.py`, `review.py`, `sheet.py`.

### The characters

- **Kid (R6 style), built from boxes.** Body pivot at height 2. Torso 2x1x2. Arms 1x1x2 from shoulder pivots at x = +-1.5. Legs 1x1x1.62, plus 1.02x1.04x0.38 shoes, from hip pivots at x = +-0.5. Head: a cylinder of radius 0.62 and height 1.22 with a 0.22 bevel. A younger sibling is the same rig at 0.8 scale; an adult is about 1.2. Flat saturated shirts and trousers, hair and hats made of boxes, and an optional name per character so a hero can return in a part 2.
- **Faces.** Draw your own in Pillow at 1024x578 with flat black strokes, then map them onto the front 130 degrees of the head. Keep the features in the middle of the texture, scaled up about 1.3x so a close-up reads on a phone. At least: smile, stern, angry, scared, panic, shock, determined, sad, laugh, smug, blush, crying, yelling and sleepy. Never copy real catalog faces.
- **The monster** (only for spooky stories): legs 0.62 thick and 4.4 tall, chest 1.6x0.7x3.4, head of radius 0.86 and height 1.8, arms 5.8 long with three 1.1-long fingers on each hand. About twice a kid's height. Body #15151A, with a thin cool edge line and a light behind it, so its whole shape reads against anything. Its face is a white emissive decal (strength about 1.15): hollow tilted eyes with no pupils, and a grin far too wide, with gaps between the teeth.

### The world: never a bare baseplate

- Write set builders: `neighborhood`, `town_center`, `park` or `forest_edge`, `school` and `interior_room` (kitchen, bedroom, classroom). Dress them with houses, porches, fences, mailboxes, trees, cars and streetlamps, all from boxes and cylinders.
- Every set calls `backdrop()`: distant houses or shops, a tree line, hills, clouds and a sun or moon, so no camera angle ever sees empty green or void.
- Several sets fit in one Blender scene, 1000 units apart, with the camera clip end at 1500 or more.
- The road runs along X with a #FAC726 centre line. Streetlamps stand every 30 units on alternating sides.
- **Day is the default.** Blue sky gradient, a sun lamp, a bright fill. Target mean luma about 95-125 per shot.
- **Night** is for spooky stories or one beat:
  - sky gradient from #34457F at the horizon to #0B1130 overhead, with tiny stars;
  - moon light #B4C6FF at 1.1;
  - grass in two noisy tones, #3F8230 to #4F9A36;
  - road #44444E to #55555F;
  - streetlamps as warm #FFBD6B spot lights of 6000 W in a 118 degree cone, bulbs at emission 2.2;
  - lit windows #FCC773, porch lights 320 W in #FFDDB0;
  - a shadowless fill from the camera.

  Nothing is ever near black: keep every shot's mean luma above 22, ideally 45-60 at night.
- Convert every colour from sRGB to linear before it goes into Blender, or everything renders washed-out grey-blue.

### Animation

- **Characters and props move on constant (stepped) keys:** that is the Roblox snap. Poses hold, then snap with a back ease (overshoot 2.2) over 0.12-0.16 s, and the face swaps on the same frame.
- **Camera, lights, sky and emission move on smooth eased keys.**
- Blender's `keyframe_insert` ignores the interpolation preference when run headless. After baking, walk every action and set each key's interpolation yourself. In Blender 4.4 and newer, fcurves live in `action.layers -> strips -> channelbags -> fcurves`; `action.fcurves` is gone. The `qa` mode proves every key is right.
- Run cycle: 2.5 Hz, legs +-52 degrees, arms +-58, a 9 degree lean. Walk slower and smaller. A flashlight arm is held out at -52 degrees.
- **Something moves in every frame:**
  - idle sway on characters;
  - a small eased push-in on every close-up;
  - swings drift at 0.33-0.42 Hz, +-7-16 degrees;
  - a rocking chair rocks at 0.75 Hz, +-9 degrees;
  - a clock's second hand ticks.

  Keep any wobble under about 4 Hz: faster motion aliases at 30 fps and flickers.
- A light that dies does one eased 0.7 s dim, ending just after its word. Never strobe or flicker on and off: on a phone it looks like a glitch.

### The camera

- Use a vertical sensor fit, so field of view is vertical: 32-44 degrees for close-ups, 46-56 for mediums, 58-70 for wides.
- Frame by intent. Pose the rig first, `view_layer.update()`, then aim from the real head position. Never aim from a guessed height.
- A close-up: the head is a third to half of the picture width, cut at the chest, with the head about 30% down from the top (above the captions). A medium is roughly knees up.
- 9:16 is narrow. Stack two-shots in depth (one kid behind the other) instead of side by side. Write a `fit()` helper that pulls the camera back until every listed point projects inside the frame (`world_to_camera_view`).
- Ray-cast from the subject to the camera before using a camera position, so it is never inside a wall, a roof, a table or a fountain.
- Reuse two or three setups per scene and cut back and forth between them. Fast cuts feel calm when the eye already knows the picture.
- Render with Eevee at 24-32 samples: Standard view transform, exposure 0, look None, no motion blur, no depth of field, absolute output paths. Frames are PNGs, and a rerun skips frames that already exist, so a stopped render resumes.

### The story

- **The first line starts "In this town, ..."** (or "In this world, ..."). The premise lands in the first 3-4 seconds.
- **Length:** 40-50 s. About 22 short lines and about 38 s of reading, 30-36 shots of 0.5-2.5 s each (median about 1.25 s).
- **Endings:** a reframe, a punchline or a question. Wholesome turns land at 45-62% of the length, twists at 78-96%.
- **The last 3 seconds put a question or a vote on screen,** such as "Which one are you picking?", "Comment A or B" or "Send this to the friend who'd open the door". Never "like or the monster gets you".
- **Pick one shape before writing a word.** Never use the same shape twice in a row, and make at most one spooky video in any three:

| Shape | Hook | Ending |
| --- | --- | --- |
| B. Power with a catch (the strongest) | "In this town, one kid could <power>, but only when <catch>." | The catch becomes the win, and the opening insult comes back as a compliment. |
| C. Rule-world (the strongest) | "In this town, everyone must <rule>, because <cost>." | Rotate four endings: spooky, the helper is the trap, the rule protects something good, or the rule backfires in a funny way. |
| A. Kind monster | "Every <place> has a <thing> that <does something scary>." | It was never hunting them. It was protecting them. |
| K. Karma | "Every day, <bully> did <mean thing> to <kid>." | The bully on the receiving end, or saved by the kid he picked on. |
| J. Versus vote | "<Kid A> and <kid B> both got <X>." | "Which one are you? Comment A or B." over a two-kid end card. |
| I. POV choice | "Imagine <someone you love> <is in danger>." | Three numbered options, each with a catch: "Which one are you picking?" |
| F. Relatable rant | "Bro, why are we even scared of <X>?" | A role reversal: the scary thing ends up scared of you. |
| D. Underdog | "Everyone expected <favourite> to win <contest>." | A character says the real reason, about kindness or effort. |

- **Ideas in the right spirit.** Use them to calibrate, then invent your own:
  - "In this town, every lie makes you one inch shorter."
  - "In this town, everybody's shadow is normal except Jay's: it moves five seconds early."
  - "In this town, every clock is seven minutes late."
  - "In this town, every dog can talk one day a year."
  - "In this town, whatever you say out loud floats over your head for an hour."
  - "Every night, the thing in the storm drain grabs one kid who's still out."
- **Kids are the audience.** Spooky, never violent. Nothing harmful is done to a child on screen. Crush stories stay innocent. Every story is original: never retell a video you have seen.
- **Write the script so the sound carries the sound words.** The narrator never says "bang", "creak" or "boom": the effects do that.

### The voice

- **Narrator by shape.** A deep, firm adult for spooky stories. A lighter, younger voice for everything else, at a fast 230-270 wpm read for first-person stories. Key lines can go to a character in that character's own voice.
- **Pace.** The final read lands at about 215 words a minute, pauses included. Speed it up with ffmpeg `atempo` only, at most 1.45x. Never change the narrator's pitch.
- **Pauses.** Cut only in real silence: below -44 dB for at least 0.06 s, keeping 35 ms of audio either side of each cut.
  - Between lines: 0.14-0.38 s, with the longest right before the twist.
  - Inside a line: about 0.11 s.
  - A planned dramatic beat (a blackout, a reveal) can hold up to 3 s, as long as the picture keeps moving.
- **A monster's line** is split off and pitched 5 semitones down (`asetrate` + `aresample` + `atempo`), slowed to 0.92x, with a short room echo (55 and 110 ms) and a lowpass at 6.5 kHz.

### Timing

- Run faster-whisper with word timestamps on the final voice file, and match the words to the script with difflib.
- Key every cut, pose snap, light change, sound cue and caption to a word index, never to a fixed second. A cut lands 0.04 s before its word.
- Whisper swallows pauses into the next word. Find the silences in the audio itself, and give each word gap the longest silence near it.

### Captions

- One word at a time, in Title Case, with no punctuation.
- Montserrat ExtraBold at 104 px, white, with a 13 px black outline and a black shadow 4 px right and 7 px down at 60% opacity.
- Key nouns are red #EC1C24. Add a small pop: scale 1.15 to 1.0 over 3 frames.
- Centred horizontally, with the middle at 64% of the screen height. If that would cover a face, move the caption for that shot. A word held across a cut keeps the previous shot's height, so check the first frame of every shot.
- Each word appears 0.03 s before it is spoken and stays until the next. The last word holds 0.25 s.

### Sound and the mix

- **Levels:**
  - Voice: speech median at -15 dB.
  - Music bed: -21 dB RMS, ducking 4 dB under every word (fast attack, about 0.25 s release).
  - Drone, for spooky stories: about -34 dB.
- **Hits:** about one big hit every 7-10 s, each trimmed so its peak lands on its word. Real foley, no generic whooshes.
  - Spooky: deep impact, sub drops, a riser into a boom, a braam, a door creak, a trailer hit with a sting.
  - Comedy: boing, pop, record scratch, gasp.
  - Warm: a soft piano bed, a swell on the key line, a chime.
- **Master:** -14 LUFS integrated, true peak under -1 dBTP. Use a 4x oversampled look-ahead limiter: a plain tanh clip overshoots after AAC.
- **Encode:** H.264 (libx264, preset slow, CRF 17, maxrate 6M, bufsize 12M, yuv420p, 30 fps, +faststart) with AAC at 256k.

### Review gates (automatic, before I see anything)

`review.py` checks these and fails loudly:

- 1080x1920, 30 fps, 40-50 s, audio and video lengths within 0.05 s, -14 LUFS (+-0.6), true peak under -1 dBTP.
- No shot over 2.5 s.
- No frozen stretch: run ffmpeg freezedetect with the caption band masked.
- Every caption is one word, Title Case, with no full stops, and never sits on a face.
- Mean luma is measured on frames scaled down to 192x108:
  - No cut jumps more than 14 levels. Fix it with a per-frame gamma and gain grade in `grade.py`, eased across each cut, not with a rerender.
  - No more than 3 whole-picture brightness swings in any second.
  - No one-frame blinks.
- `qa` passes: key interpolation, Standard view, no motion blur, no depth of field.

Then look with your own eyes. Make a contact sheet (one frame from the middle of every shot) and read the image at phone size. Check that:

- the characters are big;
- faces are readable and sit on the front of the head;
- colours are saturated, not grey;
- nothing is near black;
- no shot shows empty void, and no camera is inside geometry.

You cannot hear the mix, so say so, and judge it by the numbers. Run whisper on the final file to confirm the narration is intact.

## Part 3: test the kit

Make a 10-15 s test story: a day street, two kids, one pose snap, one character line, a vote card at the end. Push it through every stage to a finished MP4 and fix the kit until review passes. Keep the test in `stories/test/`. Write what you learned into `roblox-studio/LEARNINGS.md`: the real seconds per frame on this computer, and every gotcha you hit. Read LEARNINGS.md at the start of every future video.

## Part 4: make the video

Ask me exactly this, and wait:

"Give me your idea in one line (for example: In this town, every lie makes you one inch shorter), or type 'you pick' and I'll come up with one."

- **If I give an idea,** fit it to the best shape and keep my premise.
- **If I say "you pick",** pick a shape by the rotation rules, invent 3 ideas in it, choose the strongest, and tell me why in one line.

From here, run on full autopilot to the finished video. Do not stop to ask me anything unless I said "checkpoints" (then stop after the script, after the stills and at the end). Stop only for a real blocker you cannot work around.

1. **Story.** Claim `stories/<slug>/`, write the script and `story.json` (shape, cast, sets, about 32 shots, events, sound cues, all keyed to words).
2. **Voice.** Generate the narration (state the character count first when it costs credits), then clean the pauses and set the tempo.
3. **Timing.** Word timestamps to `timeline.json`. Any shot under 0.5 s or over 2.5 s: move its cue word and retime.
4. **Stills.** Render one half-resolution still at 12 samples from the middle of every shot, make a sheet and look at it. Fix framing, light and empty areas in `story.json`, and re-render only the stills that changed. Run `qa`.
5. **Full render.** In the background, one Blender at a time, nothing heavy alongside it. Estimate the finish time from the measured seconds per frame. If it stops, rerun: it resumes.
6. **Finish.** Grade, captions, mix, encode to `stories/<slug>/final/<slug>.mp4`.
7. **Review.** Run every gate. On a FAIL, fix it at the right stage and re-render only the frames that changed.
8. **Cover and post.** A 1080x1920 cover from a clean frame of the hook or the twist, with the first line as big text. Write `post.md` with a title, a caption and 5 hashtags.

When it is done:

- open the MP4 on my screen (`open` on a Mac, `start` on Windows, `xdg-open` on Linux);
- give me its path, the title and caption, what you checked, and what you could not check (the audio by ear);
- append the lessons to LEARNINGS.md;
- ask: "Want another one? Give me an idea or type 'you pick'."

## Rules for everything

- Everything on screen is built from code. No Roblox logos, catalog faces or assets, no AI video, no audio from other people's videos.
- One Blender render at a time. Long renders run in the background and can resume.
- Never delete my finished videos. Working frames can be removed after a video passes review, but ask first.
- Plain text, no emojis in captions.
