'use strict';
// Every Data Store table and column the code writes, declared once. GET /api/internal/schema (schema-check.js) compares it with the real Data
// Store before anyone uses Production; the test fakes refuse a column that is not here (test/schema-guard.js), so a new column is added here first.
const words = (s) => s.trim().split(/\s+/);

const SCHEMA = Object.fromEntries(Object.entries({
  // Questions and the room (store.js)
  QSession: 'code team_code host_key_hash title is_open expires_at opened_ms everyone_sees reaction_set reactions_on anytime',
  Question: 'session_code qbody qname votes status device_id created_ms reply kept',
  QVote: 'question_id device_id created_ms',
  QReaction: 'code bucket_ms take_s counts',
  // A room's permanent address (guests.js)
  GuestRoom: 'room_id host_key_hash created_ms used_ms retired',
  // Crew records and the session ledger (store.js)
  CrewNote: 'code seq rid cid cid_by session_key_hash by_id by_name by_role body at_ms take_s edited_ms deleted reactions end_s',
  CrewMessage: 'code seq rid cid cid_by session_key_hash from_id from_name from_role to_id body at_ms',
  SessionEvent: 'code seq eid kind ver cid by_id by_name by_role to_id at take_ms end_ms take_no data deleted',
  SessionState: 'code skey value seq updated',
  // Accounts, the library and connections (libstore.js)
  DeviceLink: 'user_id email user_name token_hash name created last_seen',
  LibSession: 'code owner_id owner_name owner_email title started ended youtube_id crew trashed rev timeline play mode session_key ended_by cancelled updated host_email host_name host_seen_at planned_at planner_id planner_name planner_email legacy_plan zoom_meeting_id room_rec',
  LibAccess: 'session email role invited_by scope section_ids video_mode',
  WorkDriveLink: 'user_id dc refresh_token scopes email zoho_email zuid created updated',
  LibPackage: 'session owner_id pkg_key title folder_id dc size length_s updated created state committed up_done up_total up_at poster_id versions_id media_id renders_id sections_folder',
  LibVersion: 'session name by_name by_email by_id saved file_id size media',
  LibRender: 'session file_id name size length_s by_id by_name by_email made state up_done up_at version_id timemap auto_edit take_file take_no',
  LibSectionClip: 'session section take_no start_ms end_ms clip_start_ms folder_id file_id name size length_ms state by_user by_name made updated done_bytes',
  LibGrant: 'session email zoho_email user_id perm_id state code tries next_at checked updated',
  ConnectionVault: 'user_id service creds created updated last_used',
  ConnectionToken: 'user_id service account_id label avatar app token created updated',
  YouTubeJob: 'session user_id channel_id channel_name title privacy kids file_name source src_user state bytes_done total upload_url video_id error error_code lease_owner lease_until created updated',
  CrewPlan: 'owner_id owner_name owner_email host_email host_name title planned_at state session_code session_key started ended created updated',
  CrewInvite: 'session plan email role state token_hash mail_state invited_by sent_at joined_at created',
  OwnerNudge: 'session at',
  // "Anyone with the link" (any-link.js): only a hash of the address is kept
  LibAnyLink: 'session owner_id pkg path token_hash made',
  // A room's card on the web and its share link (rooms-cards.js): only a hash of the link's token is kept
  RoomCard: 'owner_id room_id name card rev updated deleted made_on',
  RoomShare: 'token_hash room_id owner_id owner_name made',
  // A room's own link (rooms-names.js): `name` is unique
  RoomName: 'name owner_id room_id title picked',
}).map(([table, cols]) => [table, words(cols)]));

// Lab's four tables (docs/specs/lab-web.md LW1): the same columns as their Lib twins (lab-lib.js maps the names).
for (const [lab, lib] of [['LabSession', 'LibSession'], ['LabPackage', 'LibPackage'], ['LabAccess', 'LibAccess'], ['LabGrant', 'LibGrant']]) SCHEMA[lab] = SCHEMA[lib];

module.exports = { SCHEMA };
