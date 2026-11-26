// Tests for ../firestore.rules against the Firestore emulator.
// Run from this folder: npm install, then npm test.
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} from '@firebase/rules-unit-testing';
import {
  doc, getDoc, setDoc, updateDoc, deleteDoc, writeBatch,
  collection, getDocs, query, where,
} from 'firebase/firestore';

const rules = readFileSync(fileURLToPath(new URL('../firestore.rules', import.meta.url)), 'utf8');

let env;
const TEAM = 'team1';
const CODE = 'ABC234';

before(async () => {
  env = await initializeTestEnvironment({ projectId: 'demo-tracking', firestore: { rules } });
});
after(async () => { await env.cleanup(); });

beforeEach(async () => {
  await env.clearFirestore();
  // A team with its coach, one athlete, a session, and two times for that athlete.
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'users/coach'), { name: 'Coach', role: 'coach', teamID: TEAM });
    await setDoc(doc(db, 'users/ath1'), { name: 'Sam', role: 'athlete', teamID: TEAM });
    await setDoc(doc(db, `teams/${TEAM}`), { name: 'UCI', joinCode: CODE, createdBy: 'coach' });
    await setDoc(doc(db, `joinCodes/${CODE}`), { teamID: TEAM });
    await setDoc(doc(db, `teams/${TEAM}/members/coach`), { name: 'Coach', role: 'coach' });
    await setDoc(doc(db, `teams/${TEAM}/members/ath1`), { name: 'Sam', role: 'athlete', eventGroupID: 'shortSprint', genderGroupID: 'men', joinCode: CODE });
    await setDoc(doc(db, `teams/${TEAM}/workouts/w1`), { title: 'Practice' });
    await setDoc(doc(db, `teams/${TEAM}/results/coachLogged`), { athleteID: 'ath1', loggedByCoach: true, seconds: 15.8 });
    await setDoc(doc(db, `teams/${TEAM}/results/selfLogged`), { athleteID: 'ath1', loggedByCoach: false, seconds: 16.1 });
  });
});

const as = (uid) => env.authenticatedContext(uid).firestore();

describe('accounts', () => {
  it('lets someone read only their own user document', async () => {
    await assertSucceeds(getDoc(doc(as('ath1'), 'users/ath1')));
    await assertFails(getDoc(doc(as('ath1'), 'users/coach')));
  });

  it("doesn't let an athlete switch to coach", async () => {
    await assertFails(updateDoc(doc(as('ath1'), 'users/ath1'), { role: 'coach' }));
  });

  it('lets someone delete their own user document, and only theirs', async () => {
    await assertFails(deleteDoc(doc(as('ath1'), 'users/coach')));
    await assertSucceeds(deleteDoc(doc(as('ath1'), 'users/ath1')));
  });
});

describe('joining a team', () => {
  it('lets an athlete join with the current code', async () => {
    await assertSucceeds(setDoc(doc(as('ath2'), `teams/${TEAM}/members/ath2`), { name: 'Ana', role: 'athlete', joinCode: CODE }));
  });

  it('turns away a wrong code', async () => {
    await assertFails(setDoc(doc(as('ath2'), `teams/${TEAM}/members/ath2`), { name: 'Ana', role: 'athlete', joinCode: 'ZZZ999' }));
  });

  it("doesn't let someone join as a coach", async () => {
    await assertFails(setDoc(doc(as('ath2'), `teams/${TEAM}/members/ath2`), { name: 'Ana', role: 'coach', joinCode: CODE }));
  });

  it("doesn't let anyone list join codes", async () => {
    await assertFails(getDocs(collection(as('ath2'), 'joinCodes')));
  });
});

describe('groups and the plan', () => {
  it('lets an athlete rename themselves but not change their group', async () => {
    await assertSucceeds(updateDoc(doc(as('ath1'), `teams/${TEAM}/members/ath1`), { name: 'Samuel' }));
    await assertFails(updateDoc(doc(as('ath1'), `teams/${TEAM}/members/ath1`), { eventGroupID: 'longSprint' }));
  });

  it('lets the coach assign groups', async () => {
    await assertSucceeds(updateDoc(doc(as('coach'), `teams/${TEAM}/members/ath1`), { eventGroupID: 'longSprint' }));
  });

  it('lets members read the plan, and only the coach write it', async () => {
    await assertSucceeds(getDoc(doc(as('ath1'), `teams/${TEAM}/workouts/w1`)));
    await assertFails(setDoc(doc(as('ath1'), `teams/${TEAM}/workouts/w1`), { title: 'Changed' }));
    await assertSucceeds(setDoc(doc(as('coach'), `teams/${TEAM}/workouts/w1`), { title: 'Changed' }));
  });

  it('keeps people off teams they are not on', async () => {
    await assertFails(getDoc(doc(as('stranger'), `teams/${TEAM}`)));
    await assertFails(getDoc(doc(as('stranger'), `teams/${TEAM}/workouts/w1`)));
  });
});

describe('logged times', () => {
  it("lets an athlete query their own times, not a teammate's", async () => {
    const results = collection(as('ath1'), `teams/${TEAM}/results`);
    await assertSucceeds(getDocs(query(results, where('athleteID', '==', 'ath1'))));
    await assertFails(getDocs(results));
  });

  it('lets an athlete log their own time, but not as the coach or for someone else', async () => {
    const db = as('ath1');
    await assertSucceeds(setDoc(doc(db, `teams/${TEAM}/results/new`), { athleteID: 'ath1', loggedByCoach: false, seconds: 15 }));
    await assertFails(setDoc(doc(db, `teams/${TEAM}/results/new2`), { athleteID: 'ath1', loggedByCoach: true, seconds: 15 }));
    await assertFails(setDoc(doc(db, `teams/${TEAM}/results/new3`), { athleteID: 'ath2', loggedByCoach: false, seconds: 15 }));
  });

  it("doesn't let an athlete change a time the coach logged, or take over a teammate's", async () => {
    const db = as('ath1');
    await assertFails(setDoc(doc(db, `teams/${TEAM}/results/coachLogged`), { athleteID: 'ath1', loggedByCoach: false, seconds: 14.2 }));
    await assertSucceeds(setDoc(doc(db, `teams/${TEAM}/results/selfLogged`), { athleteID: 'ath1', loggedByCoach: false, seconds: 15.9 }));
    await assertSucceeds(setDoc(doc(as('coach'), `teams/${TEAM}/results/teammate`), { athleteID: 'ath9', loggedByCoach: false, seconds: 15 }));
    await assertFails(setDoc(doc(db, `teams/${TEAM}/results/teammate`), { athleteID: 'ath1', loggedByCoach: false, seconds: 12 }));
  });

  it("doesn't let an athlete delete a time the coach logged", async () => {
    await assertFails(deleteDoc(doc(as('ath1'), `teams/${TEAM}/results/coachLogged`)));
    await assertSucceeds(deleteDoc(doc(as('ath1'), `teams/${TEAM}/results/selfLogged`)));
  });
});

describe('deleting an account', () => {
  it('lets an athlete delete their own times and leave the team', async () => {
    const db = as('ath1');
    const mine = await getDocs(query(collection(db, `teams/${TEAM}/results`),
      where('athleteID', '==', 'ath1'), where('loggedByCoach', '==', false)));
    for (const result of mine.docs) await assertSucceeds(deleteDoc(result.ref));
    await assertSucceeds(deleteDoc(doc(db, `teams/${TEAM}/members/ath1`)));
    await assertSucceeds(deleteDoc(doc(db, 'users/ath1')));
  });

  it('lets the coach who made the team delete all of it, in the order the app uses', async () => {
    const db = as('coach');
    const batch = writeBatch(db);
    for (const name of ['results', 'workouts']) {
      for (const d of (await getDocs(collection(db, `teams/${TEAM}/${name}`))).docs) batch.delete(d.ref);
    }
    await assertSucceeds(batch.commit());
    await assertSucceeds(deleteDoc(doc(db, `teams/${TEAM}/members/ath1`)));
    await assertSucceeds(deleteDoc(doc(db, `joinCodes/${CODE}`)));
    await assertSucceeds(deleteDoc(doc(db, `teams/${TEAM}`)));
    await assertSucceeds(deleteDoc(doc(db, `teams/${TEAM}/members/coach`)));
    await assertSucceeds(deleteDoc(doc(db, 'users/coach')));
  });

  it("doesn't let an athlete delete the team", async () => {
    await assertFails(deleteDoc(doc(as('ath1'), `teams/${TEAM}`)));
  });
});
