# Complete typed Rockbox YP3 (SL6801) settings schema.
# Verified against the compiled rockbox.elf settings[] table by checks.rockbox-config-tests.
{
  bluetooth = {
    autoConnect = {
      cfgName = "bluetooth auto-connect";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = true;
    };
    enable = {
      cfgName = "bluetooth";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
  };
  bookmarks = {
    autocreate = {
      cfgName = "autocreate bookmarks";
      kind = "choice";
      cfgVals = [
        "off"
        "on"
        "ask"
        "recent only - on"
        "recent only - ask"
      ];
      default = "off";
    };
    autoload = {
      cfgName = "autoload bookmarks";
      kind = "choice";
      cfgVals = [
        "off"
        "on"
        "ask"
      ];
      default = "off";
    };
    autoupdate = {
      cfgName = "autoupdate bookmarks";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    useMostRecent = {
      cfgName = "use most-recent-bookmarks";
      kind = "choice";
      cfgVals = [
        "off"
        "on"
        "unique only"
        "one per track"
      ];
      default = "off";
    };
  };
  database = {
    autoupdate = {
      cfgName = "tagcache_autoupdate";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    gatherRuntimeData = {
      cfgName = "gather runtime data";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    path = {
      cfgName = "database path";
      kind = "string";
      maxLen = 81;
      default = "/.rockbox";
    };
    scanPaths = {
      cfgName = "database scan paths";
      kind = "string";
      maxLen = 161;
      default = "/";
    };
  };
  display = {
    backlightFiltersFirstKeypress = {
      cfgName = "backlight filters first keypress";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    backlightOnButtonHold = {
      cfgName = "backlight on button hold";
      kind = "choice";
      cfgVals = [
        "normal"
        "off"
        "on"
      ];
      default = "normal";
    };
    backlightTimeout = {
      cfgName = "backlight timeout";
      kind = "table";
      cfgVals = [
        "off"
        "on"
      ];
      values = [
        (-1)
        0
        1
        2
        3
        4
        5
        6
        7
        8
        9
        10
        15
        20
        25
        30
        45
        60
        90
        120
        180
        240
        300
      ];
      numValues = [
        1
        2
        3
        4
        5
        6
        7
        8
        9
        10
        15
        20
        25
        30
        45
        60
        90
        120
        180
        240
        300
      ];
      allowArbitrary = true;
      default = 15;
    };
    backlightTimeoutPlugged = {
      cfgName = "backlight timeout plugged";
      kind = "table";
      cfgVals = [
        "off"
        "on"
      ];
      values = [
        (-1)
        0
        1
        2
        3
        4
        5
        6
        7
        8
        9
        10
        15
        20
        25
        30
        45
        60
        90
        120
        180
        240
        300
      ];
      numValues = [
        1
        2
        3
        4
        5
        6
        7
        8
        9
        10
        15
        20
        25
        30
        45
        60
        90
        120
        180
        240
        300
      ];
      allowArbitrary = true;
      default = 15;
    };
    batteryDisplay = {
      cfgName = "battery display";
      kind = "choice";
      cfgVals = [
        "graphic"
        "numeric"
      ];
      default = "graphic";
    };
    bidirLimit = {
      cfgName = "bidir limit";
      kind = "int";
      min = 0;
      max = 200;
      step = 25;
      default = 50;
    };
    brightness = {
      cfgName = "brightness";
      kind = "int";
      min = 1;
      max = 10;
      step = 1;
      default = 3;
    };
    captionBacklight = {
      cfgName = "caption backlight";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    disableMainMenuScrolling = {
      cfgName = "Disable main menu scrolling";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    holdLrForScrollInList = {
      cfgName = "hold_lr_for_scroll_in_list";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = true;
    };
    invert = {
      cfgName = "invert";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    lcdSleepAfterBacklightOff = {
      cfgName = "lcd sleep after backlight off";
      kind = "table";
      cfgVals = [
        "off"
        "on"
      ];
      values = [
        (-1)
        0
        1
        2
        3
        4
        5
        6
        7
        8
        9
        10
        15
        20
        25
        30
        45
        60
        90
        120
        180
        240
        300
      ];
      numValues = [
        1
        2
        3
        4
        5
        6
        7
        8
        9
        10
        15
        20
        25
        30
        45
        60
        90
        120
        180
        240
        300
      ];
      allowArbitrary = true;
      default = 5;
    };
    listAccelStartDelay = {
      cfgName = "list_accel_start_delay";
      kind = "int";
      min = 0;
      max = 10;
      step = 1;
      default = 2;
    };
    listAccelWait = {
      cfgName = "list_accel_wait";
      kind = "int";
      min = 1;
      max = 10;
      step = 1;
      default = 3;
    };
    listOrder = {
      cfgName = "list order";
      kind = "choice";
      cfgVals = [
        "descending"
        "ascending"
      ];
      default = "descending";
    };
    listSeparatorColor = {
      cfgName = "list separator color";
      kind = "rgb";
      default = "001084";
    };
    listSeparatorHeight = {
      cfgName = "list separator height";
      kind = "table";
      cfgVals = [
        "auto"
        "off"
      ];
      values = [
        (-1)
        0
        1
        2
        3
        4
        5
        7
        9
        11
        13
        16
        20
        25
        30
      ];
      numValues = [
        1
        2
        3
        4
        5
        7
        9
        11
        13
        16
        20
        25
        30
      ];
      allowArbitrary = true;
      default = 0;
    };
    listWraparound = {
      cfgName = "list wraparound";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = true;
    };
    noBacklightOnSelectedActions = {
      cfgName = "No Backlight On Selected Actions";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    noScreenLockForSelectedActions = {
      cfgName = "No Screen Lock For Selected Actions";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    screenScrollStep = {
      cfgName = "screen scroll step";
      kind = "int";
      min = 1;
      max = 128;
      step = 1;
      default = 16;
    };
    screenScrollsOutOfView = {
      cfgName = "Screen Scrolls Out Of View";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    scrollDelay = {
      cfgName = "scroll delay";
      kind = "int";
      min = 0;
      max = 3000;
      step = 100;
      default = 1000;
    };
    scrollPaginated = {
      cfgName = "scroll paginated";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    scrollSpeed = {
      cfgName = "scroll speed";
      kind = "int";
      min = 0;
      max = 17;
      step = 1;
      default = 9;
    };
    scrollStep = {
      cfgName = "scroll step";
      kind = "int";
      min = 1;
      max = 128;
      step = 1;
      default = 6;
    };
    scrollbar = {
      cfgName = "scrollbar";
      kind = "choice";
      cfgVals = [
        "off"
        "left"
        "right"
      ];
      default = "left";
    };
    scrollbarWidth = {
      cfgName = "scrollbar width";
      kind = "int";
      min = 3;
      max = 25;
      step = 1;
      default = 6;
    };
    selectiveBacklightActions = {
      cfgName = "Selective Backlight Actions";
      kind = "int";
      min = 0;
      max = 2048;
      step = 2;
      default = 0;
    };
    selectiveScreenLockActions = {
      cfgName = "Selective Screen Lock Actions";
      kind = "int";
      min = 0;
      max = 2048;
      step = 2;
      default = 0;
    };
    selectorType = {
      cfgName = "selector type";
      kind = "choice";
      cfgVals = [
        "pointer"
        "bar (inverse)"
        "bar (color)"
        "bar (gradient)"
      ];
      default = "bar (gradient)";
    };
    showIcons = {
      cfgName = "show icons";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = true;
    };
    statusbar = {
      cfgName = "statusbar";
      kind = "choice";
      cfgVals = [
        "off"
        "top"
        "bottom"
      ];
      default = "top";
    };
    volumeDisplay = {
      cfgName = "volume display";
      kind = "choice";
      cfgVals = [
        "graphic"
        "numeric"
      ];
      default = "graphic";
    };
  };
  fileView = {
    keepDirectory = {
      cfgName = "keep directory";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    maxFilesInDir = {
      cfgName = "max files in dir";
      kind = "int";
      min = 32;
      max = 512;
      step = 32;
      default = 256;
    };
    showFilenameExts = {
      cfgName = "show filename exts";
      kind = "choice";
      cfgVals = [
        "off"
        "on"
        "unknown"
        "view_all"
      ];
      default = "view_all";
    };
    showFiles = {
      cfgName = "show files";
      kind = "choice";
      cfgVals = [
        "all"
        "supported"
        "music"
        "playlists"
      ];
      default = "supported";
    };
    showPathInBrowser = {
      cfgName = "show path in browser";
      kind = "choice";
      cfgVals = [
        "off"
        "current directory"
        "full path"
      ];
      default = "current directory";
    };
    sortCase = {
      cfgName = "sort case";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    sortDirs = {
      cfgName = "sort dirs";
      kind = "choice";
      cfgVals = [
        "alpha"
        "oldest"
        "newest"
      ];
      default = "alpha";
    };
    sortFiles = {
      cfgName = "sort files";
      kind = "choice";
      cfgVals = [
        "alpha"
        "oldest"
        "newest"
        "type"
      ];
      default = "alpha";
    };
    sortInterpretNumber = {
      cfgName = "sort interpret number";
      kind = "choice";
      cfgVals = [
        "digits"
        "numbers"
      ];
      default = "numbers";
    };
    sortPlaylists = {
      cfgName = "sort playlists";
      kind = "choice";
      cfgVals = [
        "alpha"
        "oldest"
        "newest"
      ];
      default = "alpha";
    };
    startDirectory = {
      cfgName = "start directory";
      kind = "string";
      maxLen = 81;
      default = "/";
    };
  };
  peakMeter = {
    clipHold = {
      cfgName = "peak meter clip hold";
      kind = "table";
      cfgVals = [ "eternal" ];
      values = [
        0
        1
        2
        3
        4
        5
        6
        7
        8
        9
        10
        15
        20
        25
        30
        45
        60
        90
        120
        180
        240
        300
        600
        900
        1200
        1500
        1800
        2700
        3600
        4500
        5400
      ];
      numValues = [
        1
        2
        3
        4
        5
        6
        7
        8
        9
        10
        15
        20
        25
        30
        45
        60
        90
        120
        180
        240
        300
        600
        900
        1200
        1500
        1800
        2700
        3600
        4500
        5400
      ];
      allowArbitrary = true;
      default = 60;
    };
    clipcounter = {
      cfgName = "peak meter clipcounter";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    dbfs = {
      cfgName = "peak meter dbfs";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = true;
    };
    hold = {
      cfgName = "peak meter hold";
      kind = "table";
      cfgVals = [ "off" ];
      values = [
        0
        200
        300
        500
        1000
        2000
        3000
        4000
        5000
        6000
        7000
        8000
        9000
        10000
        15000
        20000
        30000
        60000
      ];
      numValues = [
        200
        300
        500
        1000
        2000
        3000
        4000
        5000
        6000
        7000
        8000
        9000
        10000
        15000
        20000
        30000
        60000
      ];
      allowArbitrary = true;
      default = 500;
    };
    max = {
      cfgName = "peak meter max";
      kind = "int";
      min = -100;
      max = 255;
      step = 1;
      default = 0;
    };
    min = {
      cfgName = "peak meter min";
      kind = "int";
      min = -100;
      max = 255;
      step = 1;
      default = 60;
    };
    release = {
      cfgName = "peak meter release";
      kind = "int";
      min = 1;
      max = 126;
      step = 1;
      default = 8;
    };
  };
  playback = {
    autoresumeEnable = {
      cfgName = "autoresume enable";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    autoresumeNextTrack = {
      cfgName = "autoresume next track";
      kind = "choice";
      cfgVals = [
        "never"
        "all"
        "custom"
      ];
      default = "never";
    };
    autoresumeNextTrackPaths = {
      cfgName = "autoresume next track paths";
      kind = "string";
      maxLen = 161;
      default = "/podcast:/podcasts";
    };
    constrainNextFolder = {
      cfgName = "constrain next folder";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    folderNavigation = {
      cfgName = "folder navigation";
      kind = "choice";
      cfgVals = [
        "off"
        "on"
        "random"
      ];
      default = "off";
    };
    followPlaylist = {
      cfgName = "follow playlist";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    keepCurrentTrackWhenReplacingPlaylist = {
      cfgName = "keep current track when replacing playlist";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = true;
    };
    maxFilesInPlaylist = {
      cfgName = "max files in playlist";
      kind = "int";
      min = 100;
      max = 400;
      step = 100;
      default = 400;
    };
    partyMode = {
      cfgName = "party mode";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    playLog = {
      cfgName = "play log";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    playSelected = {
      cfgName = "play selected";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = true;
    };
    playlistCatalogDirectory = {
      cfgName = "playlist catalog directory";
      kind = "string";
      maxLen = 81;
      default = "/Playlists";
    };
    playlistViewerIcons = {
      cfgName = "playlist viewer icons";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = true;
    };
    playlistViewerIndices = {
      cfgName = "playlist viewer indices";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = true;
    };
    playlistViewerTrackDisplay = {
      cfgName = "playlist viewer track display";
      kind = "choice";
      cfgVals = [
        "track name"
        "full path"
        "title and album from tags"
        "title from tags"
      ];
      default = "track name";
    };
    preventTrackSkip = {
      cfgName = "prevent track skip";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    recursiveDirectoryInsert = {
      cfgName = "recursive directory insert";
      kind = "choice";
      cfgVals = [
        "off"
        "on"
        "ask"
      ];
      default = "on";
    };
    repeat = {
      cfgName = "repeat";
      kind = "choice";
      cfgVals = [
        "off"
        "all"
        "one"
        "shuffle"
      ];
      default = "off";
    };
    resumeRewind = {
      cfgName = "resume rewind";
      kind = "int";
      min = 0;
      max = 60;
      step = 5;
      default = 0;
    };
    rewindAcrossTracks = {
      cfgName = "rewind across tracks";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    rewindDurationOnPause = {
      cfgName = "rewind duration on pause";
      kind = "int";
      min = 0;
      max = 15;
      step = 1;
      default = 0;
    };
    scanMinStep = {
      cfgName = "scan min step";
      kind = "int";
      min = 1;
      max = 60;
      step = 1;
      default = 1;
    };
    seekAcceleration = {
      cfgName = "seek acceleration";
      kind = "choice";
      cfgVals = [
        "very fast"
        "fast"
        "normal"
        "slow"
        "very slow"
      ];
      default = "normal";
    };
    showQueueOptions = {
      cfgName = "show queue options";
      kind = "choice";
      cfgVals = [
        "off"
        "on"
        "in submenu"
      ];
      default = "off";
    };
    showShuffledAddingOptions = {
      cfgName = "show shuffled adding options";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = true;
    };
    shuffle = {
      cfgName = "shuffle";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    singleMode = {
      cfgName = "single mode";
      kind = "choice";
      cfgVals = [
        "off"
        "track"
        "album"
        "album artist"
        "artist"
        "composer"
        "work"
        "genre"
        "playlist"
      ];
      default = "off";
    };
    skipLength = {
      cfgName = "skip length";
      kind = "table";
      cfgVals = [
        "outro"
        "track"
      ];
      values = [
        (-1)
        0
        1
        2
        3
        4
        5
        6
        7
        8
        9
        10
        15
        20
        25
        30
        45
        60
        90
        120
        180
        240
        300
        600
        900
      ];
      numValues = [
        1
        2
        3
        4
        5
        6
        7
        8
        9
        10
        15
        20
        25
        30
        45
        60
        90
        120
        180
        240
        300
        600
        900
      ];
      allowArbitrary = true;
      default = 0;
    };
    warnWhenErasingDynamicPlaylist = {
      cfgName = "warn when erasing dynamic playlist";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = true;
    };
  };
  radio = {
    fmRegion = {
      cfgName = "fm_region";
      kind = "choice";
      cfgVals = [
        "eu"
        "us"
        "jp"
        "kr"
        "it"
        "wo"
      ];
      default = "eu";
    };
    fmr = {
      cfgName = "fmr";
      kind = "string";
      maxLen = 33;
      prefix = "/.rockbox/fmpresets/";
      suffix = ".fmr";
      default = "-";
    };
    forceFmMono = {
      cfgName = "force fm mono";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    syncRdsTime = {
      cfgName = "sync_rds_time";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
  };
  recording = {
    channels = {
      cfgName = "rec channels";
      kind = "choice";
      cfgVals = [
        "stereo"
        "mono"
      ];
      default = "stereo";
    };
    cliplight = {
      cfgName = "cliplight";
      kind = "choice";
      cfgVals = [
        "off"
        "main"
      ];
      default = "off";
    };
    format = {
      cfgName = "rec format";
      kind = "choice";
      cfgVals = [
        "wave"
        "aiff"
        "wvpk"
        "mpa3"
      ];
      default = "wave";
    };
    frequency = {
      cfgName = "rec frequency";
      kind = "choice";
      cfgVals = [ "44" ];
      default = "44";
    };
    leftGain = {
      cfgName = "rec left gain";
      kind = "int";
      min = -100;
      max = 255;
      step = 1;
      default = 22;
    };
    micGain = {
      cfgName = "rec mic gain";
      kind = "int";
      min = -100;
      max = 255;
      step = 1;
      default = 84;
    };
    monoMode = {
      cfgName = "rec mono mode";
      kind = "choice";
      cfgVals = [
        "L+R"
        "L"
        "R"
      ];
      default = "L+R";
    };
    mp3EncBitrate = {
      cfgName = "mp3_enc bitrate";
      kind = "choice";
      cfgVals = [
        "8"
        "16"
        "24"
        "32"
        "40"
        "48"
        "56"
        "64"
        "80"
        "96"
        "112"
        "128"
        "144"
        "160"
        "192"
        "224"
        "256"
        "320"
      ];
      default = "128";
    };
    path = {
      cfgName = "rec path";
      kind = "string";
      maxLen = 81;
      default = "/Recordings";
    };
    prerecordingTime = {
      cfgName = "prerecording time";
      kind = "int";
      min = 0;
      max = 5;
      step = 1;
      default = 0;
    };
    rightGain = {
      cfgName = "rec right gain";
      kind = "int";
      min = -100;
      max = 255;
      step = 1;
      default = 22;
    };
    sizesplit = {
      cfgName = "rec sizesplit";
      kind = "choice";
      cfgVals = [
        "off"
        "5MB"
        "10MB"
        "15MB"
        "32MB"
        "64MB"
        "75MB"
        "100MB"
        "128MB"
        "256MB"
        "512MB"
        "650MB"
        "700MB"
        "1GB"
        "1.5GB"
        "1.75GB"
      ];
      default = "off";
    };
    source = {
      cfgName = "rec source";
      kind = "choice";
      cfgVals = [
        "mic"
        "fmradio"
      ];
      default = "mic";
    };
    splitMethod = {
      cfgName = "rec split method";
      kind = "choice";
      cfgVals = [
        "Time"
        "Filesize"
      ];
      default = "Time";
    };
    splitType = {
      cfgName = "rec split type";
      kind = "choice";
      cfgVals = [
        "Split"
        "Stop"
        "Shutdown"
      ];
      default = "Split";
    };
    timesplit = {
      cfgName = "rec timesplit";
      kind = "table";
      cfgVals = [ "off" ];
      values = [
        0
        5
        10
        15
        30
        60
        74
        80
        120
        240
        360
        480
        600
        720
        1080
        1440
      ];
      numValues = [
        5
        10
        15
        30
        60
        74
        80
        120
        240
        360
        480
        600
        720
        1080
        1440
      ];
      allowArbitrary = true;
      default = 0;
    };
    triggerMinGap = {
      cfgName = "trigger min gap";
      kind = "table";
      cfgVals = [ "off" ];
      values = [
        0
        1
        2
        5
        10
        15
        20
        25
        30
        60
        120
        300
        600
      ];
      numValues = [
        1
        2
        5
        10
        15
        20
        25
        30
        60
        120
        300
        600
      ];
      allowArbitrary = false;
      default = 1;
    };
    triggerMode = {
      cfgName = "trigger mode";
      kind = "choice";
      cfgVals = [
        "off"
        "once"
        "repeat"
      ];
      default = "off";
    };
    triggerStartDuration = {
      cfgName = "trigger start duration";
      kind = "table";
      cfgVals = [ "off" ];
      values = [
        0
        1
        2
        5
        10
        15
        20
        25
        30
        60
        120
        300
        600
      ];
      numValues = [
        1
        2
        5
        10
        15
        20
        25
        30
        60
        120
        300
        600
      ];
      allowArbitrary = false;
      default = 0;
    };
    triggerStartThresholdDb = {
      cfgName = "trigger start threshold dB";
      kind = "int";
      min = -89;
      max = 0;
      step = 1;
      default = -35;
    };
    triggerStartThresholdLinear = {
      cfgName = "trigger start threshold linear";
      kind = "int";
      min = 0;
      max = 100;
      step = 1;
      default = 5;
    };
    triggerStopDuration = {
      cfgName = "trigger stop duration";
      kind = "table";
      cfgVals = [ "off" ];
      values = [
        0
        1
        2
        5
        10
        15
        20
        25
        30
        60
        120
        300
        600
      ];
      numValues = [
        1
        2
        5
        10
        15
        20
        25
        30
        60
        120
        300
        600
      ];
      allowArbitrary = false;
      default = 0;
    };
    triggerStopThresholdDb = {
      cfgName = "trigger stop threshold dB";
      kind = "int";
      min = -89;
      max = 0;
      step = 1;
      default = -45;
    };
    triggerStopThresholdLinear = {
      cfgName = "trigger stop threshold linear";
      kind = "int";
      min = 0;
      max = 100;
      step = 1;
      default = 10;
    };
    triggerType = {
      cfgName = "trigger type";
      kind = "choice";
      cfgVals = [
        "stop"
        "pause"
        "nf stp"
      ];
      default = "stop";
    };
  };
  sound = {
    afrEnabled = {
      cfgName = "afr enabled";
      kind = "choice";
      cfgVals = [
        "off"
        "weak"
        "moderate"
        "strong"
      ];
      default = "off";
    };
    balance = {
      cfgName = "balance";
      kind = "int";
      min = -100;
      max = 100;
      step = 1;
      default = 0;
    };
    beep = {
      cfgName = "beep";
      kind = "choice";
      cfgVals = [
        "off"
        "weak"
        "moderate"
        "strong"
      ];
      default = "off";
    };
    channels = {
      cfgName = "channels";
      kind = "choice";
      cfgVals = [
        "stereo"
        "mono"
        "custom"
        "mono left"
        "mono right"
        "karaoke"
        "swap"
      ];
      default = "stereo";
    };
    compressorAttackTime = {
      cfgName = "compressor attack time";
      kind = "int";
      min = 0;
      max = 30;
      step = 5;
      default = 5;
    };
    compressorKnee = {
      cfgName = "compressor knee";
      kind = "choice";
      cfgVals = [
        "hard knee"
        "soft knee"
      ];
      default = "soft knee";
    };
    compressorMakeupGain = {
      cfgName = "compressor makeup gain";
      kind = "choice";
      cfgVals = [
        "off"
        "auto"
      ];
      default = "auto";
    };
    compressorRatio = {
      cfgName = "compressor ratio";
      kind = "choice";
      cfgVals = [
        "2:1"
        "4:1"
        "6:1"
        "10:1"
        "limit"
      ];
      default = "4:1";
    };
    compressorReleaseTime = {
      cfgName = "compressor release time";
      kind = "int";
      min = 100;
      max = 1000;
      step = 100;
      default = 500;
    };
    compressorThreshold = {
      cfgName = "compressor threshold";
      kind = "int";
      min = -24;
      max = 0;
      step = 3;
      default = 0;
    };
    crossfeed = {
      cfgName = "crossfeed";
      kind = "choice";
      cfgVals = [
        "off"
        "meier"
        "custom"
      ];
      default = "off";
    };
    crossfeedCrossGain = {
      cfgName = "crossfeed cross gain";
      kind = "int";
      min = -120;
      max = -30;
      step = 5;
      default = -60;
    };
    crossfeedDirectGain = {
      cfgName = "crossfeed direct gain";
      kind = "int";
      min = -60;
      max = 0;
      step = 5;
      default = -15;
    };
    crossfeedHfAttenuation = {
      cfgName = "crossfeed hf attenuation";
      kind = "int";
      min = -240;
      max = -60;
      step = 5;
      default = -160;
    };
    crossfeedHfCutoff = {
      cfgName = "crossfeed hf cutoff";
      kind = "int";
      min = 500;
      max = 2000;
      step = 100;
      default = 700;
    };
    ditheringEnabled = {
      cfgName = "dithering enabled";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    eqEnabled = {
      cfgName = "eq enabled";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    eqFilter0 = {
      cfgName = "eq filter 0";
      kind = "eqFilter";
    };
    eqFilter1 = {
      cfgName = "eq filter 1";
      kind = "eqFilter";
    };
    eqFilter2 = {
      cfgName = "eq filter 2";
      kind = "eqFilter";
    };
    eqFilter3 = {
      cfgName = "eq filter 3";
      kind = "eqFilter";
    };
    eqFilter4 = {
      cfgName = "eq filter 4";
      kind = "eqFilter";
    };
    eqFilter5 = {
      cfgName = "eq filter 5";
      kind = "eqFilter";
    };
    eqFilter6 = {
      cfgName = "eq filter 6";
      kind = "eqFilter";
    };
    eqFilter7 = {
      cfgName = "eq filter 7";
      kind = "eqFilter";
    };
    eqFilter8 = {
      cfgName = "eq filter 8";
      kind = "eqFilter";
    };
    eqFilter9 = {
      cfgName = "eq filter 9";
      kind = "eqFilter";
    };
    eqPrecut = {
      cfgName = "eq precut";
      kind = "int";
      min = 0;
      max = 240;
      step = 1;
      default = 0;
    };
    pbe = {
      cfgName = "pbe";
      kind = "int";
      min = 0;
      max = 100;
      step = 25;
      default = 0;
    };
    pbePrecut = {
      cfgName = "pbe precut";
      kind = "int";
      min = -45;
      max = 0;
      step = 1;
      default = -25;
    };
    perceptualVolumeStepCount = {
      cfgName = "perceptual volume step count";
      kind = "int";
      min = 10;
      max = 100;
      step = 5;
      default = 25;
    };
    replaygainNoclip = {
      cfgName = "replaygain noclip";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    replaygainPreamp = {
      cfgName = "replaygain preamp";
      kind = "int";
      min = -120;
      max = 120;
      step = 5;
      default = 0;
    };
    replaygainType = {
      cfgName = "replaygain type";
      kind = "choice";
      cfgVals = [
        "track"
        "album"
        "track shuffle"
        "off"
      ];
      default = "track shuffle";
    };
    sideOnly = {
      cfgName = "side only";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    speakerMode = {
      cfgName = "speaker mode";
      kind = "choice";
      cfgVals = [
        "off"
        "on"
      ];
      default = "on";
    };
    stereoWidth = {
      cfgName = "stereo_width";
      kind = "int";
      min = 0;
      max = 250;
      step = 5;
      default = 100;
    };
    surroundBalance = {
      cfgName = "surround balance";
      kind = "int";
      min = 0;
      max = 99;
      step = 1;
      default = 35;
    };
    surroundEnabled = {
      cfgName = "surround enabled";
      kind = "table";
      cfgVals = [ "off" ];
      values = [
        0
        5
        8
        10
        15
        30
      ];
      numValues = [
        5
        8
        10
        15
        30
      ];
      allowArbitrary = false;
      default = 0;
    };
    surroundFx1 = {
      cfgName = "surround_fx1";
      kind = "int";
      min = 600;
      max = 8000;
      step = 200;
      default = 3400;
    };
    surroundFx2 = {
      cfgName = "surround_fx2";
      kind = "int";
      min = 40;
      max = 400;
      step = 40;
      default = 320;
    };
    surroundMix = {
      cfgName = "surround mix";
      kind = "int";
      min = 0;
      max = 100;
      step = 5;
      default = 50;
    };
    volumeAdjustmentMode = {
      cfgName = "volume adjustment mode";
      kind = "choice";
      cfgVals = [
        "direct"
        "perceptual"
      ];
      default = "perceptual";
    };
    volumeFade = {
      cfgName = "volume fade";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = true;
    };
    volumeLimit = {
      cfgName = "volume limit";
      kind = "int";
      min = -89;
      max = 0;
      step = 1;
      default = 0;
    };
  };
  system = {
    carAdapterMode = {
      cfgName = "car adapter mode";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    chargeLimit = {
      cfgName = "charge limit";
      kind = "int";
      min = 50;
      max = 100;
      step = 10;
      default = 100;
    };
    contextWps = {
      cfgName = "context_wps";
      kind = "custom";
    };
    defaultCodepage = {
      cfgName = "default codepage";
      kind = "choice";
      cfgVals = [
        "iso8859-1"
        "iso8859-7"
        "iso8859-8"
        "cp1251"
        "iso8859-11"
        "cp1256"
        "iso8859-9"
        "iso8859-2"
        "cp1250"
        "cp1252"
        "sjis"
        "gb2312"
        "ksx1001"
        "big5"
        "utf-8"
      ];
      default = "utf-8";
    };
    delayBeforeResume = {
      cfgName = "delay before resume";
      kind = "int";
      min = 5;
      max = 30;
      step = 5;
      default = 5;
    };
    idlePoweroff = {
      cfgName = "idle poweroff";
      kind = "int";
      min = 0;
      max = 60;
      step = 1;
      default = 10;
    };
    keyclick = {
      cfgName = "keyclick";
      kind = "choice";
      cfgVals = [
        "off"
        "weak"
        "moderate"
        "strong"
      ];
      default = "off";
    };
    keyclickRepeats = {
      cfgName = "keyclick repeats";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    keypressRestartsSleeptimer = {
      cfgName = "keypress restarts sleeptimer";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    rootMenuOrder = {
      cfgName = "root menu order";
      kind = "custom";
    };
    showShutdownMessage = {
      cfgName = "show shutdown message";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = true;
    };
    sleeptimerDuration = {
      cfgName = "sleeptimer duration";
      kind = "int";
      min = 5;
      max = 300;
      step = 5;
      default = 30;
    };
    sleeptimerOnStartup = {
      cfgName = "sleeptimer on startup";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    startInScreen = {
      cfgName = "start in screen";
      kind = "choice";
      cfgVals = [
        "previous"
        "root"
        "files"
        "db"
        "wps"
        "menu"
        "recording"
        "radio"
        "bookmarks"
        "plugin"
      ];
      default = "root";
    };
    timeFormat = {
      cfgName = "time format";
      kind = "choice";
      cfgVals = [
        "24hour"
        "12hour"
      ];
      default = "24hour";
    };
    usbMode = {
      cfgName = "usb mode";
      kind = "choice";
      cfgVals = [
        "mass storage"
        "charge"
      ];
      default = "mass storage";
    };
  };
  theme = {
    backdrop = {
      cfgName = "backdrop";
      kind = "string";
      maxLen = 81;
      default = "/.rockbox/backdrops/cabbiev2.bmp";
    };
    backgroundColor = {
      cfgName = "background color";
      kind = "rgb";
      default = "000000";
    };
    filetypeColours = {
      cfgName = "filetype colours";
      kind = "string";
      maxLen = 33;
      prefix = "/.rockbox/themes/";
      suffix = ".colours";
      default = "-";
    };
    fms = {
      cfgName = "fms";
      kind = "string";
      maxLen = 33;
      prefix = "/.rockbox/wps/";
      suffix = ".fms";
      default = "cabbiev2";
    };
    font = {
      cfgName = "font";
      kind = "string";
      maxLen = 33;
      prefix = "/.rockbox/fonts/";
      suffix = ".fnt";
      default = "12-Adobe-Helvetica";
    };
    foregroundColor = {
      cfgName = "foreground color";
      kind = "rgb";
      default = "0079ce";
    };
    glyphs = {
      cfgName = "glyphs";
      kind = "int";
      min = 50;
      max = 65540;
      step = 10;
      default = 250;
    };
    iconset = {
      cfgName = "iconset";
      kind = "string";
      maxLen = 33;
      prefix = "/.rockbox/icons/";
      suffix = ".bmp";
      default = "tango_icons.12x12";
    };
    kbd = {
      cfgName = "kbd";
      kind = "string";
      maxLen = 33;
      prefix = "/.rockbox/";
      suffix = ".kbd";
      default = "-";
    };
    lang = {
      cfgName = "lang";
      kind = "string";
      maxLen = 33;
      prefix = "/.rockbox/langs/";
      suffix = ".lng";
      default = "";
    };
    lineSelectorEndColor = {
      cfgName = "line selector end color";
      kind = "rgb";
      default = "0060b4";
    };
    lineSelectorStartColor = {
      cfgName = "line selector start color";
      kind = "rgb";
      default = "0053ff";
    };
    lineSelectorTextColor = {
      cfgName = "line selector text color";
      kind = "rgb";
      default = "000000";
    };
    sbs = {
      cfgName = "sbs";
      kind = "string";
      maxLen = 33;
      prefix = "/.rockbox/wps/";
      suffix = ".sbs";
      default = "-";
    };
    uiViewport = {
      cfgName = "ui viewport";
      kind = "string";
      maxLen = 64;
      default = "-";
    };
    viewersIconset = {
      cfgName = "viewers iconset";
      kind = "string";
      maxLen = 33;
      prefix = "/.rockbox/icons/";
      suffix = ".bmp";
      default = "tango_icons_viewers.12x12";
    };
    wps = {
      cfgName = "wps";
      kind = "string";
      maxLen = 33;
      prefix = "/.rockbox/wps/";
      suffix = ".wps";
      default = "cabbiev2";
    };
  };
  voice = {
    announceBatteryLevel = {
      cfgName = "Announce Battery Level";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    talkDir = {
      cfgName = "talk dir";
      kind = "choice";
      cfgVals = [
        "off"
        "number"
        "spell"
      ];
      default = "off";
    };
    talkDirClip = {
      cfgName = "talk dir clip";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    talkFile = {
      cfgName = "talk file";
      kind = "choice";
      cfgVals = [
        "off"
        "number"
        "spell"
      ];
      default = "off";
    };
    talkFileClip = {
      cfgName = "talk file clip";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    talkFiletype = {
      cfgName = "talk filetype";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = false;
    };
    talkMenu = {
      cfgName = "talk menu";
      kind = "bool";
      cfgVals = [
        "off"
        "on"
      ];
      default = true;
    };
    talkMixerLevel = {
      cfgName = "talk mixer level";
      kind = "int";
      min = 0;
      max = 100;
      step = 5;
      default = 100;
    };
  };
}
