// Checks that friending in firestore.rules takes both people: a friend
// code alone must not open anyone's todos - and that 가계부 stays its
// owner's, friends or not. Runs against the emulator only:
//
//   firebase emulators:exec --only firestore --project demo-todo-on "node tool/friend_rules_test.mjs"
//
// The writes mirror FirestoreService: followUser = request or accept,
// unfollowUser = unfriend, decline or cancel.

const project = process.env.GCLOUD_PROJECT ?? 'demo-todo-on';
const host = process.env.FIRESTORE_EMULATOR_HOST ?? '127.0.0.1:8080';
const root = `projects/${project}/databases/(default)/documents`;
const api = `http://${host}/v1/${root}`;

const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
// The emulator takes unsigned tokens.
const token = (uid) =>
  uid === 'owner'
    ? 'owner'
    : `${b64({ alg: 'none', typ: 'JWT' })}.${b64({
        iss: `https://securetoken.google.com/${project}`,
        aud: project,
        sub: uid,
        user_id: uid,
        iat: 0,
        exp: 9999999999,
        auth_time: 0,
        firebase: { sign_in_provider: 'custom', identities: {} },
      })}.`;

async function call(uid, method, path, body) {
  const res = await fetch(`${api}${path}`, {
    method,
    headers: {
      Authorization: `Bearer ${token(uid)}`,
      'Content-Type': 'application/json',
    },
    body: body && JSON.stringify(body),
  });
  return res.status;
}

const fields = (data) => ({
  fields: Object.fromEntries(
    Object.entries(data).map(([k, v]) => [
      k,
      typeof v === 'boolean' ? { booleanValue: v } : { stringValue: String(v) },
    ]),
  ),
});
const set = (path, data = { addedAt: 'now' }) => ({
  update: { name: `${root}/${path}`, ...fields(data) },
});
const del = (path) => ({ delete: `${root}/${path}` });
const commit = (uid, writes) => call(uid, 'POST', ':commit', { writes });
const read = (uid, path) => call(uid, 'GET', `/${path}`);
// The same query as FirestoreService.watchFriendTodos.
const listTodos = (uid, owner) =>
  call(uid, 'POST', `/users/${owner}:runQuery`, {
    structuredQuery: {
      from: [{ collectionId: 'todos' }],
      where: {
        fieldFilter: {
          field: { fieldPath: 'categoryIsPrivate' },
          op: 'EQUAL',
          value: { booleanValue: false },
        },
      },
    },
  });

// The same query as FirestoreService.watchLedgerMonth.
const listLedger = (uid, owner) => {
  const day = (op, stringValue) => ({
    fieldFilter: { field: { fieldPath: 'dateKey' }, op, value: { stringValue } },
  });
  return call(uid, 'POST', `/users/${owner}:runQuery`, {
    structuredQuery: {
      from: [{ collectionId: 'ledger' }],
      where: {
        compositeFilter: {
          op: 'AND',
          filters: [
            day('GREATER_THAN_OR_EQUAL', '2026-12-01'),
            day('LESS_THAN_OR_EQUAL', '2026-12-31'),
          ],
        },
      },
    },
  });
};

const followUser = (me, them) =>
  commit(me, [set(`users/${me}/following/${them}`), set(`users/${them}/followers/${me}`)]);
const unfollowUser = (me, them) =>
  commit(me, [
    del(`users/${me}/following/${them}`),
    del(`users/${me}/followers/${them}`),
    del(`users/${them}/following/${me}`),
    del(`users/${them}/followers/${me}`),
  ]);
// What the old app did on "add": all four docs at once.
const oldFollowUser = (me, them) =>
  commit(me, [
    set(`users/${me}/following/${them}`),
    set(`users/${me}/followers/${them}`),
    set(`users/${them}/following/${me}`),
    set(`users/${them}/followers/${me}`),
  ]);

let failed = 0;
async function expect(label, statusPromise, want) {
  const got = await statusPromise;
  const ok = want === 'allow' ? got === 200 : got === 403;
  if (!ok) failed++;
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label} (${got}, want ${want})`);
}

await fetch(`http://${host}/emulator/v1/${root}`, { method: 'DELETE' });
for (const uid of ['jiwoo', 'sora', 'mallory', 'old']) {
  await commit('owner', [
    set(`users/${uid}`, { nickname: uid }),
    set(`users/${uid}/todos/open`, { title: 'shared', categoryIsPrivate: false }),
    set(`users/${uid}/todos/secret`, { title: 'mine', categoryIsPrivate: true }),
  ]);
}
// A friendship from before requests: all four docs, nobody accepted.
await commit('owner', [
  set('users/jiwoo/following/old'),
  set('users/jiwoo/followers/old'),
  set('users/old/following/jiwoo'),
  set('users/old/followers/jiwoo'),
]);

// The hole: adding someone by code used to write into their lists too.
await expect('old 4-way add is refused', oldFollowUser('mallory', 'jiwoo'), 'deny');
await expect(
  "nobody can write themselves into someone's following",
  commit('mallory', [set('users/jiwoo/following/mallory')]),
  'deny',
);
await expect('a request goes through', followUser('mallory', 'jiwoo'), 'allow');
await expect('...but opens no profile', read('mallory', 'users/jiwoo'), 'deny');
await expect('...nor a todo', read('mallory', 'users/jiwoo/todos/open'), 'deny');
await expect('...nor the todo list', listTodos('mallory', 'jiwoo'), 'deny');
await expect('the asked can see who asked', read('jiwoo', 'users/mallory'), 'allow');
await expect('declining clears both sides', unfollowUser('jiwoo', 'mallory'), 'allow');
await expect(
  "a stranger can't read someone's lists",
  call('mallory', 'POST', '/users/jiwoo:runQuery', {
    structuredQuery: { from: [{ collectionId: 'following' }] },
  }),
  'deny',
);

await expect('sora asks jiwoo', followUser('sora', 'jiwoo'), 'allow');
await expect('cancelling clears both sides', unfollowUser('sora', 'jiwoo'), 'allow');
await expect('sora asks again', followUser('sora', 'jiwoo'), 'allow');
await expect('still closed before the accept', read('sora', 'users/jiwoo'), 'deny');
await expect('jiwoo accepts', followUser('jiwoo', 'sora'), 'allow');
await expect('friends read the profile', read('sora', 'users/jiwoo'), 'allow');
await expect('friends read shared todos', read('sora', 'users/jiwoo/todos/open'), 'allow');
await expect('...and the shared todo list', listTodos('sora', 'jiwoo'), 'allow');
await expect('private todos stay private', read('sora', 'users/jiwoo/todos/secret'), 'deny');
const ledgerLine = { dateKey: '2026-12-27', category: '식비' };
await expect('my 가계부 line is saved', commit('jiwoo', [set('users/jiwoo/ledger/l1', ledgerLine)]), 'allow');
await expect('...and my month listed', listLedger('jiwoo', 'jiwoo'), 'allow');
await expect("a friend can't read a line", read('sora', 'users/jiwoo/ledger/l1'), 'deny');
await expect('...nor list the month', listLedger('sora', 'jiwoo'), 'deny');
await expect('...nor write one', commit('sora', [set('users/jiwoo/ledger/l2', ledgerLine)]), 'deny');
await expect('...nor delete one', commit('sora', [del('users/jiwoo/ledger/l1')]), 'deny');
await expect('and I can delete mine', commit('jiwoo', [del('users/jiwoo/ledger/l1')]), 'allow');
await expect(
  "a third person can't remove a friendship",
  commit('mallory', [del('users/jiwoo/following/sora')]),
  'deny',
);
await expect(
  "...or someone's request",
  commit('mallory', [del('users/jiwoo/followers/sora')]),
  'deny',
);
await expect('unfriending clears both sides', unfollowUser('sora', 'jiwoo'), 'allow');
await expect('unfriended means closed again', read('sora', 'users/jiwoo'), 'deny');

await expect('existing friends keep access', read('old', 'users/jiwoo/todos/open'), 'allow');
await expect('...both ways', read('jiwoo', 'users/old'), 'allow');

console.log(failed ? `${failed} failed` : 'all passed');
process.exit(failed ? 1 : 0);
