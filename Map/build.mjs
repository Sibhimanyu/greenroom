#!/usr/bin/env node
// Generates docs/map.html: the interactive "how Greenroom works" map.
// Plain Node, no npm install. Run from the repo root:  node Map/build.mjs
//
// Reads:  AGENTS.md, codemap/*.md, App/**/*.swift (declared types and who mentions them),
//         Map/data/plain.json, Map/data/flows.json, Map/data/overview.json (hand-written),
//         Map/template.html
// Writes: docs/map.html (JS and data inlined, opens by double-click, no network; no libraries)

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const MAP = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(MAP, '..');
const read = (p) => fs.readFileSync(path.join(ROOT, p), 'utf8');
const warnings = [];
const warn = (m) => warnings.push(m);

// ---------------------------------------------------------------- areas

// One area per codemap. `dirs` are the folders under App/ it owns.
const AREAS = [
  { id: 'app-core', codemap: 'app-core', name: 'App core' },
  { id: 'ui', codemap: 'ui', name: 'Main window and settings' },
  { id: 'ui-meeting', codemap: 'ui-meeting', name: 'Meeting window' },
  { id: 'zoom', codemap: 'zoom', name: 'Zoom' },
  { id: 'stage', codemap: 'stage', name: 'Stage' },
  { id: 'layout', codemap: 'layout', name: 'Layout' },
  { id: 'recording', codemap: 'recording', name: 'Recording' },
  { id: 'cues', codemap: 'cues', name: 'Cues' },
  { id: 'screenroom', codemap: 'screenroom', name: 'Screenroom' },
  { id: 'editor', codemap: 'editor', name: 'Editor' },
  { id: 'build', codemap: 'build-test-release', name: 'Build, test, release' },
];
const DIR_AREA = { Zoom: 'zoom', Stage: 'stage', Layout: 'layout', Recording: 'recording', Screenroom: 'screenroom', Editor: 'editor', Cues: 'cues' };
// Files that ui.md and ui-meeting.md both list: where they live in the map.
const BOTH_TO_MEETING = new Set(['MeetingControls', 'MeetingMenuPanel', 'Tiles']);

// ---------------------------------------------------------------- parts
// Ordered rules per area; the first regex that matches the file's path under App/
// (no ".swift") wins. A file nothing matches goes to "Other" and is printed.
const R = (s) => new RegExp(s);
const PARTS = {
  'app-core': [
    ['coordinator', 'Coordinator', R('^CoordinatorController')],
    ['start-end', 'Start and end', R('^(StartChoreography|RecordStartFlow|LiveExitRules|SessionPhase)$')],
    ['app-shell', 'App shell and updates', R('^(GreenroomApp|AppDelegate|UpdateGate|Notifier|Shelved|MainWindowVisibility)$')],
    ['meeting-rules', 'Meeting bar and window rules', R('^(MeetingBarPlacement|MeetingCollapseRules|MeetingMorph|MeetingShrinkRules|ShareVisibilityRules)$')],
    ['meeting-surface', 'Meeting surface owner', R('^Meeting/')],
    ['shortcuts', 'Shortcuts and hotkeys', R('^(Shortcut|HotkeyManager)')],
    ['settings-data', 'Saved settings', R('^Settings/')],
    ['account', 'Account and analytics', R('^(Account|Analytics)/')],
    ['audio', 'Audio helpers', R('^Audio/')],
    ['browser', 'Built-in browser and chrome windows', R('^(Browser|Chrome)/')],
    ['debug', 'Debug tools', R('^Debug/')],
    ['youtube-signin', 'YouTube sign-in and routes', R('^YouTube/(YouTubeAuth|YouTubeOAuth|YouTubeAccountChoiceRules|YouTubeRouteRules|YouTubeGuideFlowRules)$')],
    ['youtube-upload', 'YouTube upload', R('^YouTube/')],
    ['crash-reports', 'Crash reports and logs', R('^CrashReport/')],
  ],
  zoom: [
    ['sdk-client', 'SDK client', R('^Zoom/(ZoomMeetingSDKClient(\\+(ActionEvents|Control|Room|Recording))?|ZoomMeetingSDKJWT)$')],
    ['video-in', 'Other people\'s video and shares', R('^Zoom/(ZoomMeetingSDKClient\\+(Share|ViewVideo|VideoDraw)|VideoBudget|VideoDrawing|VideoFocusRules|VideoProbe.*|VideoSubscriptionRules|SubscribeBackoff)$')],
    ['video-out', 'Our camera feed', R('^Zoom/(ZoomVideoSender|I420Converter|MeetingVideoSizeNegotiation|HostVideoRules)$')],
    ['audio', 'Meeting audio', R('^Zoom/(ZoomMeetingAudioFeed|MeetingAudioRules)$')],
    ['chat', 'Chat bridge', R('^Zoom/ZoomChatBridge$')],
    ['setup-flow', 'Setup flow and checks', R('^Zoom/(ZoomSetupFlow|ZoomActor.*|SetupForMe|ZoomPage.*|ZoomPurposeRules|ZoomGuide.*|ZoomSetupCheck.*|ZoomSignInChecker|ZoomCheckActionRules|ZoomClipboardRules|ZoomCoachScript|ZoomMarketplace.*|ZoomStartOverRules|ZoomWindowManager)$')],
    ['signin', 'Sign-in, routes and keys', R('^Zoom/(ZoomUserAuth.*|ZoomRoute.*|ZoomSignIn.*|SecretStore|ZoomLoopbackListener|ZoomScopes|ZoomRESTAccess)$')],
    ['rest', 'Meetings over REST', R('^Zoom/(ZoomServerToServerClient|ZoomProfile|ZoomPersonalRoom|ZoomMeetingLinkParser|NewMeetingRequest|PersonalRoomSettingsRules|ZoomRecordingSettings.*|MeetingEditRules|MeetingEndWords)$')],
    ['room-rules', 'Roster and room rules', R('^Zoom/(HandsUpOrdering|MeetingRoomLedgers|MeetingShareRules|ParticipantAvatarStore|ParticipantRecordingRules|RecentSpeakers)$')],
  ],
  stage: [
    ['compositor', 'Compositor and frames', R('^Stage/(StageCompositor|StageRenderer|StageConfiguration|StageFrame.*|StageLayout|StagePreviewSink|StageScreenSource|PreviewFpsLog)$')],
    ['screen', 'Screen capture', R('^Stage/(ScreenAppMatch|ScreenRecovery|ScreenWindowRules)$')],
    ['share-target', 'Which window is shared', R('^Stage/(ShareTarget.*|ShareVisibleWindows|SlideShowFollow)$')],
    ['cameras', 'Cameras', R('^Stage/(CameraState|CameraProbe|CameraDeviceFilterRules|LocalDeviceResolver|CameraBackgroundChoice|AudioOnlyCard)$')],
    ['looks', 'Looks and cutout', R('^Stage/(CameraEffects|CameraLook|CutoutPublisher|WebcamShape|ShapePreview.*)$')],
    ['director', 'Camera director', R('^Stage/(CameraDirector.*|CameraAimRules|MainPersonSelector)$')],
    ['presence', 'Camera bubble (presence)', R('^Stage/Presence')],
  ],
  layout: [
    ['templates', 'Layout templates', R('^Layout/(LayoutTemplate|LayoutBuiltIns|WorkspaceLayout|LayoutCamera|Visibility|EveryonePicture)$')],
    ['setups', 'Meeting setups', R('^Layout/MeetingSetup')],
    ['engine', 'Resolving and placing', R('^Layout/(LayoutEngine|LayoutGeometry|LayoutPlacementRules|LayoutDisplayCrossing|DisplayResolver|DisplayPlan|StrandedWindowRule)$')],
    ['displays', 'Displays', R('^Layout/(DisplayMonitor|DisplayChangeRules)$')],
    ['windows', 'Moving windows', R('^Layout/(AppWindowManager|MainPaneManager|StartTimeout)$')],
    ['app-picker', 'App catalog and picker', R('^Layout/(AppCatalog|AppPickerCatalog|AppPickerRules)$')],
    ['editor-rules', 'Layout editor rules', R('^Layout/(LayoutEditHistory|LayoutEditorRules)$')],
    ['room-screen', 'Room screen', R('^Layout/Room')],
  ],
  recording: [
    ['recorder', 'Session recorder', R('^Recording/(SessionRecorder|StageEncoder.*|AudioMixer|MicrophoneTap|PauseClock|ClipRing)$')],
    ['folders', 'Session folders and clips', R('^Recording/(SessionFolders|SessionFolderRules|SessionMetadata|SessionSummary|SessionThumbnails|SessionClips|SessionClipExporter)$')],
    ['crash', 'Crash recovery', R('^Recording/CrashRecovery')],
    ['layers', 'Take layers and voices', R('^Recording/(TakeLayers|TakeVoices|Layer.*|VoiceRules|ChatLogRules)$')],
    ['marks', 'Screen marks and input', R('^Recording/(ScreenAnnotation.*|CameraWhiteboard|InputEventTracker)$')],
  ],
  screenroom: [
    ['report', 'Review and report', R('^Screenroom/(ScreenroomReviewController|ScreenroomReport.*|ScreenroomLibrary|ScreenroomNote|ScreenroomSettingsTab|ScreenroomDefaults)$')],
    ['export', 'Exports', R('^Screenroom/(ScreenroomExport.*|ScreenroomVideoExport)$')],
    ['analysis', 'Analysis', R('^Screenroom/(ScreenroomAnalysis.*|ScreenroomAnalyst|ScreenroomAgent|ScreenroomInsights|ScreenroomRubric|ScreenroomCohort|ScreenroomETA|ScreenroomRunRules|ScreenroomFrames|ScreenroomPresence|ScreenroomSpeechMetrics|AnalysisUsage)$')],
    ['transcribe', 'Transcription and Whisper', R('^Screenroom/(ScreenroomTranscriber|ScreenroomAudio|ScreenroomProcessReaper|ScreenroomWhisper|Whisper.*)$')],
  ],
  editor: [
    ['page', 'Editor page and model', R('^Editor/(EditorPage.*|EditorView|EditorViewModel|EditorConfig|EditorTheme|EditorRecordingLibrary|RecordingEvents|TimeFormatting|PlayerContainerView|EditorShortcutSheet|EditorKeyRules)$')],
    ['timeline', 'Timeline and edits', R('^Editor/(Timeline.*|EditSequence|EditComposition|EditUndoRules)$')],
    ['inspector', 'Inspector', R('^Editor/(EditorInspector|InspectorRules)$')],
    ['takes', 'Takes and clips', R('^Editor/(TakeJoinRules|EditorTakes.*)$')],
    ['voices', 'Voices', R('^Editor/(EditorVoices.*|VoiceTracksRules)$')],
    ['layers', 'Layers and re-compositing', R('^Editor/(EditorLayer.*|LayerCompositor|LayerEdits|LayerEditUIRules|LayerFrameRebuilder|LayerRecomposeRules)$')],
    ['viewer', 'Viewer overlays', R('^Editor/(AnnotationOverlayView|ArrowDragLayer|CropOverlayView|EditorViewerDirect.*|ViewerDirectRules)$')],
    ['export', 'Effects and saving', R('^Editor/(EffectsRenderer|VideoExporter|ExportScaler|SaveSheetRules)$')],
  ],
  cues: [
    ['controller', 'Controller and surfaces', R('^Cues/(CuesController|CoordinatorController\\+Cues|CuesTransport|CuesAvailability|CuesMenuBar)$')],
    ['hearing', 'Hearing the meeting', R('^Cues/(Transcriber|CuesWhisperTranscriber|MicStream|RollingTranscript|CuesStabiliser|CuesVocabulary|ModelAssets)$')],
    ['detect', 'Spotting mentions', R('^Cues/(MentionDetector|FoundationModelsDetector|TitleMatch)$')],
    ['cards', 'Links and cards', R('^Cues/(LinkResolver|CueCard|CueCardView|CuesRailBlock|ThumbnailLoader)$')],
  ],
  ui: [
    ['main-window', 'Main window shell', R('^UI/(ContentView|MainWindow.*|PageChrome|SidebarRules|LaunchSplash|DockHint|WindowFrost|WindowFrameRules|WindowStack.*)$')],
    ['onboarding', 'Onboarding', R('^UI/Onboarding')],
    ['home', 'Home and Record', R('^UI/(Home.*|Preview(?!CameraDrag).*|ForThisMeetingLine|RecorderVisibility|RecordingChrome)$')],
    ['camera-ui', 'Camera and mic controls', R('^UI/(Camera.*|LookSummary|WebcamShapePreview|PresenceBubble.*|PreviewCameraDrag|MicrophoneSection|SelfView.*)$')],
    ['layout-ui', 'Layout pickers and canvas', R('^UI/(Layout.*|AppPickerPopover|RoomScreenInspector)$')],
    ['scheduling', 'Scheduling and rooms', R('^UI/(NewScheduledMeetingSheet|PersonalRoomSettingsSheet|ScheduledPickerField|MeetingEditContent)$')],
    ['sessions', 'Sessions and report pages', R('^UI/(Session.*|Sessions.*|Transcript.*|TakesAndClipsRules|FullScreenPlayer|PlayerControlRules|RecordingsView|Analysis.*|UploadPrompt|YouTube(?!SettingsTab).*)$')],
    ['settings', 'Settings tabs', R('^UI/(Settings.*|.*SettingsTab|ShareTargetSettings)$')],
    ['zoom-ui', 'Zoom setup screens', R('^UI/Zoom')],
    ['menu-bar', 'Menu bar, island and bar', R('^UI/(MenuBar.*|Notch.*|MeetingBar.*|PresentMenu.*)$')],
    ['chat-ui', 'Chat window', R('^UI/Chat')],
    ['sharing', 'Share and visibility', R('^UI/(SharePopout|WindowShareController|WindowSeenReader|Visibility.*|ParticipantAvatar)$')],
    ['marks-ui', 'Screen marks', R('^UI/(AnnotationToolbar|WhiteboardViews)$')],
    ['components', 'Shared components', R('^UI/(Glass|GreenroomPopover|PopoverPlacement|Segmented.*|Fields|Toast|SolidSheet|ClosureButton|TileAppearance|MeetingSheet.*|ZoomAutopilotHUD|OnboardingPlacement)$')],
  ],
  'ui-meeting': [
    ['window', 'Meeting window', R('^UI/MeetingWindow/')],
    ['toolbar', 'Toolbar and top bar', R('^UI/(MeetingToolbar.*|MeetingTopBar.*|MeetingControls)$')],
    ['menus', 'Meeting menus', R('^UI/(MeetingMenu.*|MeetingViewsMenu|MenuPanelPlacement|PresentMenu.*)$')],
    ['view-windows', 'View windows', R('^UI/MeetingVideo/')],
    ['people', 'Participant console and people', R('^UI/(ParticipantConsole/(?!Self)|ParticipantClickRules|PeoplePopOut|MuteHintRules|RecordRequestNotice)')],
    ['self-view', 'Self view', R('^UI/(ParticipantConsole/Self.*|SelfViewRules|StopVideoRules)$')],
    ['tiles', 'Tiles and theme', R('^UI/(MeetingTheme|MeetingTileChrome|Tiles)$')],
  ],
};

// Parts of the build area are not Swift. Their files come from named folders and are listed
// from disk, so the map stays true when scripts are added.
const BUILD_PARTS = [
  ['project', 'Project and build files', ['project.yml', 'Vendor', 'Bench', 'apptics-config.plist.example']],
  ['tests', 'Tests', ['Tests']],
  ['scripts', 'Scripts', ['scripts']],
  ['site', 'Website and docs', ['docs']],
  ['design', 'Design and brand', ['DESIGN.md', 'Branding', 'GLOSSARY.md']],
  ['map', 'This map', ['Map']],
];

// ---------------------------------------------------------------- read codemaps

function splitSections(md) {
  const sections = []; let cur = { title: '', lines: [] };
  for (const line of md.split('\n')) {
    const m = /^(#{1,3})\s+(.*)/.exec(line);
    if (m) { sections.push(cur); cur = { title: m[2], level: m[1].length, lines: [] }; } else cur.lines.push(line);
  }
  sections.push(cur);
  return sections;
}

function parseCodemap(id, name) {
  const md = read(`codemap/${name}.md`);
  const sections = splitSections(md);
  const lead = sections[0].lines.concat(sections[1] && sections[1].level === 1 ? [] : []);
  // The text under the H1 up to the first H2.
  const h1idx = sections.findIndex((s) => s.level === 1);
  const intro = [];
  for (let i = h1idx; i < sections.length; i++) {
    if (i > h1idx && sections[i].level <= 2) break;
    intro.push(...sections[i].lines);
  }
  const description = intro.join('\n').trim().split(/\n\s*\n/).slice(0, 2).join('\n\n');
  // File table rows: first cell = path(s), second = what it owns.
  const rows = [];
  let inFiles = false;
  for (const s of sections) {
    if (s.level === 2) inFiles = /^Files/i.test(s.title);
    if (!inFiles) continue;
    for (const line of s.lines) {
      if (!/^\|/.test(line) || /^\|\s*-/.test(line)) continue;
      const cells = line.split('|').slice(1, -1).map((c) => c.trim());
      if (cells.length < 2 || /^(path|file)/i.test(cells[0])) continue;
      rows.push({ path: cells[0], owns: cells[1], types: cells[2] || '' });
    }
  }
  // "To change X" and "Gotchas": bullet lines.
  const notes = [];
  let inNotes = null;
  for (const s of sections) {
    if (s.level === 2) inNotes = /^To change/i.test(s.title) ? 'change' : /^Gotchas/i.test(s.title) ? 'gotcha' : null;
    if (!inNotes) continue;
    let cur = null;
    for (const line of s.lines) {
      if (/^\s*[-*]\s+/.test(line) || /^\s*\d+\.\s+/.test(line)) { cur = { kind: inNotes, text: line.replace(/^\s*([-*]|\d+\.)\s+/, '') }; notes.push(cur); }
      else if (/^\s{2,}\S/.test(line) && cur) cur.text += ' ' + line.trim();
      else if (!line.trim()) cur = null;
    }
  }
  return { id, name, description, rows, notes, md };
}

const codemaps = Object.fromEntries(AREAS.map((a) => [a.id, parseCodemap(a.id, a.codemap)]));
const agents = read('AGENTS.md');

// ---------------------------------------------------------------- swift files

function walk(dir) {
  const out = [];
  for (const e of fs.readdirSync(path.join(ROOT, dir), { withFileTypes: true })) {
    const p = `${dir}/${e.name}`;
    if (e.isDirectory()) out.push(...walk(p)); else if (e.name.endsWith('.swift')) out.push(p);
  }
  return out;
}
const swiftFiles = walk('App').sort();

const uiMeetingFilesSection = codemaps['ui-meeting'].md.split('## How it fits')[0];
const uiFilesSection = codemaps['ui'].md.split('## How it fits')[0];
const mentions = (text, base) => new RegExp('\\b' + base.replace(/[+.]/g, '\\$&') + '(\\.swift)?\\b').test(text);

function areaOf(rel) { // rel: path under App/ without .swift
  const parts = rel.split('/');
  if (parts.length > 1 && DIR_AREA[parts[0]]) return DIR_AREA[parts[0]];
  if (parts[0] === 'UI') {
    if (/^UI\/(MeetingWindow|MeetingVideo|ParticipantConsole)\//.test(rel)) return 'ui-meeting';
    const base = parts[parts.length - 1];
    const inM = mentions(uiMeetingFilesSection, base), inU = mentions(uiFilesSection, base);
    if (inM && inU) return BOTH_TO_MEETING.has(base) ? 'ui-meeting' : 'ui';
    if (inM) return 'ui-meeting';
    return 'ui';
  }
  return 'app-core';
}

const STRIP = /\/\*[\s\S]*?\*\/|\/\/[^\n]*|"(?:[^"\\\n]|\\.)*"/g;
const files = swiftFiles.map((p) => {
  const rel = p.replace(/^App\//, '').replace(/\.swift$/, '');
  const text = fs.readFileSync(path.join(ROOT, p), 'utf8');
  const code = text.replace(STRIP, ' ');
  const declared = new Set(), extended = new Set();
  const declRe = /^(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:public|private|fileprivate|internal|open|final|indirect)\s+)*(class|struct|enum|protocol|actor|extension)\s+([A-Z]\w*)/gm;
  let m;
  while ((m = declRe.exec(code))) (m[1] === 'extension' ? extended : declared).add(m[2]);
  const idents = new Set(code.match(/\b[A-Za-z_]\w*\b/g) || []);
  const area = areaOf(rel);
  return { path: p, rel, base: rel.split('/').pop(), area, declared: [...declared], extended: [...extended], idents, lines: text.split('\n').length };
});

// part assignment
const unplaced = [];
for (const f of files) {
  const rules = PARTS[f.area] || [];
  const hit = rules.find(([, , re]) => re.test(f.rel));
  if (hit) f.part = `${f.area}/${hit[0]}`;
  else { f.part = `${f.area}/other`; unplaced.push(f.path); }
}

// ---------------------------------------------------------------- build parts list

const partList = []; // {id, area, name}
for (const a of AREAS) {
  if (a.id === 'build') continue;
  for (const [slug, name] of PARTS[a.id]) partList.push({ id: `${a.id}/${slug}`, area: a.id, name });
  if (files.some((f) => f.part === `${a.id}/other`)) partList.push({ id: `${a.id}/other`, area: a.id, name: 'Other' });
}
for (const [slug, name] of BUILD_PARTS) partList.push({ id: `build/${slug}`, area: 'build', name });
const partIds = new Set(partList.map((p) => p.id));

// non-Swift files for the build area
function listTree(rel, limit = 400) {
  const abs = path.join(ROOT, rel);
  if (!fs.existsSync(abs)) return [];
  const st = fs.statSync(abs);
  if (st.isFile()) return [rel];
  const out = [];
  const stack = [rel];
  while (stack.length && out.length < limit) {
    const d = stack.pop();
    for (const e of fs.readdirSync(path.join(ROOT, d), { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
      if (e.name.startsWith('.') || e.name === 'node_modules' || e.name === 'vendor') continue;
      const p = `${d}/${e.name}`;
      if (e.isDirectory()) {
        // Show big media/asset folders as one entry.
        if (/(\.xcassets|\/brand|\/release|\/screenshots|fixtures|actor-mocks)$/.test(p) || e.name === 'Vendor') out.push(p + '/'); else stack.push(p);
      } else if (!/\.(png|jpg|jpeg|tiff|gif|mp4|mov|ico|icns)$/i.test(e.name)) out.push(p);
    }
  }
  return out.sort();
}
const buildFiles = {};
for (const [slug, , roots] of BUILD_PARTS) buildFiles[`build/${slug}`] = [...new Set(roots.flatMap((r) => listTree(r)))];

// ---------------------------------------------------------------- reference edges

const typeFiles = new Map(); // type -> [file idx]
files.forEach((f, i) => f.declared.forEach((t) => { if (!typeFiles.has(t)) typeFiles.set(t, []); typeFiles.get(t).push(i); }));
const COMMON = new Set(['State', 'Event', 'Phase', 'Kind', 'Mode', 'Model', 'Config', 'Configuration', 'Item', 'Entry', 'Key', 'Role', 'Action', 'Result', 'Step', 'Rules', 'Words', 'Style', 'View', 'Content', 'Layout', 'Window', 'Frame', 'Source', 'Sink', 'Store', 'Flow', 'Page', 'Tab', 'Row', 'Card', 'Panel', 'Sheet', 'Button', 'Label', 'Icon', 'Text', 'Menu']);
const usable = new Map();
for (const [t, idx] of typeFiles) {
  if (t.length < 5 || COMMON.has(t) || idx.length > 3) continue;
  usable.set(t, idx);
}
const partEdges = new Map(); // "a>b" -> {w, types: Map}
const addEdge = (map, a, b, type) => {
  const k = a + '>' + b;
  let e = map.get(k); if (!e) { e = { w: 0, types: new Map() }; map.set(k, e); }
  e.w++; e.types.set(type, (e.types.get(type) || 0) + 1);
};
const seenPair = new Set();
files.forEach((f, i) => {
  for (const id of f.idents) {
    const targets = usable.get(id); if (!targets) continue;
    for (const j of targets) {
      if (j === i) continue;
      const g = files[j];
      if (g.part === f.part) continue;
      const pk = i + ':' + j;
      if (seenPair.has(pk)) { // same file pair, other type: count the type, not another weight
        const e = partEdges.get(f.part + '>' + g.part); if (e) e.types.set(id, (e.types.get(id) || 0) + 1);
        continue;
      }
      seenPair.add(pk);
      addEdge(partEdges, f.part, g.part, id);
    }
  }
});
const areaEdges = new Map();
for (const [k, e] of partEdges) {
  const [a, b] = k.split('>').map((p) => p.split('/')[0]);
  if (a === b) continue;
  const kk = a + '>' + b;
  let x = areaEdges.get(kk); if (!x) { x = { w: 0, types: new Map() }; areaEdges.set(kk, x); }
  x.w += e.w; for (const [t, n] of e.types) x.types.set(t, (x.types.get(t) || 0) + n);
}
const edgeOut = (map) => [...map].map(([k, e]) => {
  const [s, t] = k.split('>');
  return { s, t, w: e.w, types: [...e.types].sort((a, b) => b[1] - a[1]).slice(0, 6).map(([n]) => n) };
}).sort((a, b) => b.w - a.w);

// ---------------------------------------------------------------- per-part detail from codemaps

const stripTicks = (s) => s.replace(/\s+/g, ' ').trim();
function rowsFor(file) {
  const out = [];
  for (const cm of Object.values(codemaps)) {
    for (const r of cm.rows) {
      if (mentions(r.path, file.base)) out.push({ cm: cm.id, r });
    }
  }
  return out;
}
const allNotes = Object.values(codemaps).flatMap((cm) => cm.notes.map((n) => ({ ...n, cm: cm.id })));

function noteMatchers(fs_) {
  const names = new Set();
  for (const f of fs_) {
    if (f.base.length >= 7 && !/^(Tiles|Fields|Glass|Toast)$/.test(f.base)) names.add(f.base);
    for (const t of f.declared) if (t.length >= 8 && typeFiles.get(t).length === 1) names.add(t);
  }
  return [...names];
}

const partsOut = partList.map((p) => {
  const fl = files.filter((f) => f.part === p.id);
  const areaId = p.area;
  let owns = [], notes = [], filesOut;
  if (areaId === 'build') {
    filesOut = (buildFiles[p.id] || []).map((x) => ({ path: x, types: [] }));
    const cm = codemaps.build;
    const keys = BUILD_PARTS.find(([s]) => `build/${s}` === p.id)[2];
    owns = cm.rows.filter((r) => keys.some((k) => r.path.replace(/`/g, '').includes(k) || r.path.includes(k.toLowerCase()))).map((r) => ({ path: stripTicks(r.path), owns: stripTicks(r.owns) }));
    notes = cm.notes.filter((n) => keys.some((k) => n.text.includes(k))).map((n) => ({ kind: n.kind, text: stripTicks(n.text) }));
  } else {
    filesOut = fl.map((f) => ({ path: f.path, types: f.declared.slice(0, 8) }));
    const seen = new Set();
    for (const f of fl) for (const { r } of rowsFor(f)) {
      if (seen.has(r.owns)) continue; seen.add(r.owns);
      owns.push({ path: stripTicks(r.path), owns: stripTicks(r.owns) });
    }
    const names = noteMatchers(fl);
    for (const n of allNotes) {
      if (names.some((nm) => new RegExp('\\b' + nm.replace(/[+]/g, '\\+') + '\\b').test(n.text))) notes.push({ kind: n.kind, text: stripTicks(n.text), from: n.cm });
    }
  }
  return {
    id: p.id, area: areaId, name: p.name, files: filesOut,
    fileCount: filesOut.length, lines: fl.reduce((s, f) => s + f.lines, 0),
    types: [...new Set(fl.flatMap((f) => f.declared))].slice(0, 40),
    owns: owns.slice(0, 6), ownsMore: Math.max(0, owns.length - 6),
    notes: notes.slice(0, 8), notesMore: Math.max(0, notes.length - 8),
  };
});

// ---------------------------------------------------------------- hand-written data

const plain = JSON.parse(read('Map/data/plain.json'));
const flows = JSON.parse(read('Map/data/flows.json'));
const overview = JSON.parse(read('Map/data/overview.json'));

for (const a of AREAS) if (!plain.areas?.[a.id]) warn(`plain.json: missing area ${a.id}`);
for (const p of partList) if (!plain.parts?.[p.id]) warn(`plain.json: missing part ${p.id}`);
for (const k of Object.keys(plain.parts || {})) if (!partIds.has(k)) warn(`plain.json: unknown part ${k}`);
for (const k of Object.keys(plain.areas || {})) if (!AREAS.some((a) => a.id === k)) warn(`plain.json: unknown area ${k}`);
// Overview: boxes sit on a grid; every box links to an area (and optionally a part).
{
  const KINDS = ['process', 'input', 'data', 'external'], ZONES = ['mac', 'internet'];
  const ids = new Set(), cells = new Set();
  for (const b of overview.boxes) {
    if (ids.has(b.id)) warn(`overview: duplicate box ${b.id}`);
    ids.add(b.id);
    if (!KINDS.includes(b.kind)) warn(`overview ${b.id}: kind must be one of ${KINDS.join('|')}`);
    if (!ZONES.includes(b.zone)) warn(`overview ${b.id}: zone must be mac|internet`);
    if (!b.band && (b.zone === 'internet') !== (b.col === overview.netCol)) warn(`overview ${b.id}: internet boxes (and only they) sit in column ${overview.netCol}`);
    if (!AREAS.some((a) => a.id === b.area)) warn(`overview ${b.id}: unknown area ${b.area}`);
    if (b.part && !partIds.has(b.part)) warn(`overview ${b.id}: unknown part ${b.part}`);
    if (b.part && partList.find((p) => p.id === b.part)?.area !== b.area) warn(`overview ${b.id}: part ${b.part} is not in area ${b.area}`);
    if (!b.title || !b.plain || !b.eng) warn(`overview ${b.id}: title, plain and eng are required`);
    const c = `${b.col},${b.row}`;
    if (cells.has(c)) warn(`overview ${b.id}: grid cell ${c} is taken`);
    cells.add(c);
  }
  for (const a of overview.arrows) {
    if (!ids.has(a.from) || !ids.has(a.to)) warn(`overview arrow ${a.from} > ${a.to}: unknown box`);
    if (!['local', 'net'].includes(a.scope)) warn(`overview arrow ${a.from} > ${a.to}: scope must be local|net`);
    if (!['stream', 'oneshot'].includes(a.flow)) warn(`overview arrow ${a.from} > ${a.to}: flow must be stream|oneshot`);
    const [f, t] = [a.from, a.to].map((x) => overview.boxes.find((b) => b.id === x));
    if (f && t && a.scope === 'local' && (f.zone === 'internet' || t.zone === 'internet')) warn(`overview arrow ${a.from} > ${a.to}: touches the internet, so scope must be net`);
  }
}
for (const fl of flows) {
  fl.steps.forEach((s, i) => {
    if (s.zone && !['mac', 'internet'].includes(s.zone)) warn(`flow ${fl.id} step ${i + 1}: zone must be mac|internet`);
    if (s.kind && !['process', 'input', 'data', 'external'].includes(s.kind)) warn(`flow ${fl.id} step ${i + 1}: kind must be process|input|data|external`);
    if (s.arrow && !['local', 'net'].includes(s.arrow)) warn(`flow ${fl.id} step ${i + 1}: arrow must be local|net`);
    if (!partIds.has(s.part)) warn(`flow ${fl.id} step ${i + 1}: unknown part ${s.part}`);
    const m = /^(.+?):(\d+)$/.exec(s.ref || '');
    if (!m) { warn(`flow ${fl.id} step ${i + 1}: ref must be file:line`); return; }
    const abs = path.join(ROOT, m[1]);
    if (!fs.existsSync(abs)) { warn(`flow ${fl.id} step ${i + 1}: ${m[1]} does not exist`); return; }
    const n = fs.readFileSync(abs, 'utf8').split('\n').length;
    if (+m[2] > n) warn(`flow ${fl.id} step ${i + 1}: ${m[1]} has only ${n} lines`);
    const f = files.find((x) => x.path === m[1]);
    if (f && f.part !== s.part) warn(`flow ${fl.id} step ${i + 1}: ${m[1]} is in ${f.part}, step says ${s.part}`);
  });
}

// ---------------------------------------------------------------- data blob

const areasOut = AREAS.map((a) => {
  const cm = codemaps[a.id];
  const ps = partsOut.filter((p) => p.area === a.id);
  return {
    id: a.id, name: a.name, codemap: `codemap/${a.codemap}.md`,
    description: cm.description,
    parts: ps.map((p) => p.id),
    fileCount: ps.reduce((s, p) => s + p.fileCount, 0),
    swift: a.id !== 'build',
  };
});

const data = {
  generated: { files: files.length, note: 'Generated by Map/build.mjs from AGENTS.md, codemap/*.md and App/**/*.swift' },
  agentsIntro: agents.split('\n').slice(2, 8).join(' ').replace(/\s+/g, ' ').trim(),
  areas: areasOut, parts: partsOut, plain, flows, overview,
  areaEdges: edgeOut(areaEdges), partEdges: edgeOut(partEdges),
};

const json = JSON.stringify(data).replace(/</g, '\\u003c').replace(/\u2028/g, '\\u2028').replace(/\u2029/g, '\\u2029');
let html = fs.readFileSync(path.join(MAP, 'template.html'), 'utf8');
html = html.replace('/*__DATA__*/null', () => json);
fs.writeFileSync(path.join(ROOT, 'docs', 'map.html'), html);

// ---------------------------------------------------------------- report

const countBy = (arr, f) => arr.reduce((m, x) => ((m[f(x)] = (m[f(x)] || 0) + 1), m), {});
console.log(`docs/map.html written (${(html.length / 1024).toFixed(0)} KB)`);
console.log(`Swift files: ${files.length}; placed: ${files.length - unplaced.length}; unplaced: ${unplaced.length}`);
for (const u of unplaced) console.log(`  UNPLACED -> Other: ${u}`);
console.log(`Areas: ${areasOut.length}; parts: ${partsOut.length}; area edges: ${data.areaEdges.length}; part edges: ${data.partEdges.length}`);
console.log('Parts per area: ' + Object.entries(countBy(partsOut, (p) => p.area)).map(([a, n]) => `${a}=${n}`).join(' '));
console.log(`Overview: ${overview.boxes.length} boxes, ${overview.arrows.length} arrows`);
console.log(`Flows: ${flows.map((f) => `${f.id} (${f.steps.length} steps)`).join(', ')}`);
for (const w of warnings) console.log('WARNING: ' + w);
if (warnings.length) process.exitCode = 1;
