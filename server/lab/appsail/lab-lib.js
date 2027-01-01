'use strict';
// Lab's own view of the Data Store (docs/specs/lab-web.md LW1). Greenroom's modules run a second time over this `lib`: the four library tables
// they ask for are Lab's twins, the person's own connections are the shared ones, and every other table reads as empty and takes no write.
// So a Lab call can never write a Greenroom row, whatever the shared module behind it does.
//   makeLabLib(lib) -> {insert, select, update, remove}
const TABLES = { LibSession: 'LabSession', LibPackage: 'LabPackage', LibAccess: 'LabAccess', LibGrant: 'LabGrant' };
// The account's own rows: the signed-in device, the WorkDrive connection, and "the owner was told to reconnect".
const SHARED = new Set(['DeviceLink', 'WorkDriveLink', 'ConnectionVault', 'ConnectionToken', 'OwnerNudge']);

// The seven tables of labs (docs/specs/lab-admin.md LA1 and LA7): Lab's own, under their own names.
const LABS_TABLES = ['LabPlace', 'LabMember', 'LabLaptop', 'LabBooking', 'LabHistory', 'LabJoin', 'LabCare'];
// The four of live sessions (API-live.md).
const LIVE_TABLES = ['LabLive', 'LabLiveEvent', 'LabLiveSlot', 'LabLiveSignal'];
// The host's lasting create-only upload permission (upload-grant.js).
const UPLOAD_TABLES = ['LabUploadPermission'];

function makeLabLib(lib) {
  // OwnerNudge is keyed by session id, and Lab's ids can be the same numbers as Greenroom's: Lab's keys carry a prefix.
  const keyed = (t, values) => (t === 'OwnerNudge' && values && values.session !== undefined ? { ...values, session: 'lab:' + values.session } : values);
  const nameOf = (t) => (Object.hasOwn(TABLES, t) ? TABLES[t] : SHARED.has(t) || [LABS_TABLES, LIVE_TABLES, UPLOAD_TABLES].some((list) => list.includes(t)) ? t : '');
  const writable = (t) => {
    const name = nameOf(t);
    if (!name) throw new Error(`Lab does not write ${t}`);
    return name;
  };
  return {
    insert: async (t, row) => lib.insert(writable(t), keyed(t, row)),
    select: async (t, where) => (nameOf(t) ? lib.select(nameOf(t), keyed(t, where)) : []),
    update: async (t, id, patch) => lib.update(writable(t), id, keyed(t, patch)),
    remove: async (t, id) => lib.remove(writable(t), id),
  };
}

module.exports = { makeLabLib, TABLES, SHARED, LABS_TABLES, LIVE_TABLES, UPLOAD_TABLES };
