TRASH-MOB OUTLINE RECORDER

In Field Awareness, turn on Record trash-mob outlines below performance diagnostics.
The switch defaults to Off and stays set between matches. With it on, Darktide logs
nearby ordinary enemies, their projected body positions, outline colors and layers.
You can play normally. If you previously used the separate HordeOutlineRecorder
test mod, remove its line from mod_load_order.txt to avoid duplicate samples.

WINDOWS SCREENSHOTS AND END-OF-MATCH REPORTS

Install the mod in the game's mods folder. Keep this tools folder inside it.
For images and automatic match reports, use 64-bit Python 3.12 for Windows.
Open a terminal in this folder and run the first command once on each PC.

    py -3.12 -m pip install --user -r requirements.txt
    py -3.12 recorder.py

Start the second command before playing and leave it running through the scoreboard.
The helper follows the foreground Darktide game window. It saves horde images,
quiet comparison images, and measurements around heads, torsos and feet.
It records locally. You choose whether to share anything.

After the match, paste the following path into File Explorer:

    %LOCALAPPDATA%\Field Awareness\Outline recordings

Open index.html for the mission list, or Exports for each finished match's JSON.
Each mission page shows the number of usable frames and missing or rejected frames.
Training is excluded from the report's completed gameplay comparison count.
An orange pixel can belong to an overlapping enemy or scenery. Inspect the linked
game frames when investigating a change. An event with missing frames still has
telemetry but cannot establish the color that was visible on screen.

Switch recording off in the menu to stop sampling. To stop the helper gracefully,
run this in another PowerShell window:

    New-Item -Force -ItemType File "$env:LOCALAPPDATA\Field Awareness\Outline recordings\stop.request"

Image capture pauses near 1.4 GB of stored data or below 1 GB of free space.
Close the helper before moving older mission folders and matching exports elsewhere.
