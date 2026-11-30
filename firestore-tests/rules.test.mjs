// Tests for firestore.rules against the Firestore emulator.
// Run from this folder: npm install && npm test (needs Java for the emulator).

import { readFileSync } from 'node:fs';
import { after, before, beforeEach, describe, test } from 'node:test';
import { assertFails, assertSucceeds, initializeTestEnvironment } from '@firebase/rules-unit-testing';
import { collection, deleteDoc, doc, getDoc, getDocs, query, setDoc, updateDoc, where, writeBatch } from 'firebase/firestore';
import { addDoc } from 'firebase/firestore';

const TEAM = 'team1';
const OTHER_TEAM = 'team2';
const CODE = 'ABC234';

let env;

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-tracking',
    firestore: { rules: readFileSync(new URL('../firestore.rules', import.meta.url), 'utf8') },
  });
});

after(async () => {
  await env.cleanup();
});

// Two teams: team1 (coach, athlete, athlete2) and team2 (otherCoach).
beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'users/coach'), { name: 'Coach', role: 'coach', teamID: TEAM });
    await setDoc(doc(db, 'users/athlete'), { name: 'Athlete', role: 'athlete', teamID: TEAM });
    await setDoc(doc(db, `teams/${TEAM}`), { name: 'Team', joinCode: CODE, createdBy: 'coach' });
    await setDoc(doc(db, `joinCodes/${CODE}`), { teamID: TEAM });
    await setDoc(doc(db, `teams/${TEAM}/members/coach`), { name: 'Coach', role: 'coach', eventGroupID: '', genderGroupID: '' });
    await setDoc(doc(db, `teams/${TEAM}/members/athlete`), { name: 'Athlete', role: 'athlete', eventGroupID: 'shortSprint', genderGroupID: 'men', joinCode: CODE });
    await setDoc(doc(db, `teams/${TEAM}/members/athlete2`), { name: 'Athlete 2', role: 'athlete', eventGroupID: 'shortSprint', genderGroupID: 'women', joinCode: CODE });
    await setDoc(doc(db, `teams/${TEAM}/results/coachTime`), { athleteID: 'athlete', loggedByCoach: true, seconds: 12.3 });
    await setDoc(doc(db, `teams/${TEAM}/results/ownTime`), { athleteID: 'athlete', loggedByCoach: false, seconds: 12.5 });
    await setDoc(doc(db, `teams/${TEAM}/results/otherTime`), { athleteID: 'athlete2', loggedByCoach: false, seconds: 13.1 });
    await setDoc(doc(db, `teams/${TEAM}/workouts/w1`), { title: 'Speed' });
    await setDoc(doc(db, `teams/${TEAM}/templates/t1`), { name: 'Week 12' });
    // Chats: men only (athlete is in), hand-picked athlete2, and a team announcement chat.
    const chat = (name, audience, isAnnouncement = false) => ({
      name, audience, isAnnouncement, isWholeTeam: audience.includes('team'), groupIDs: [], memberIDs: [], createdBy: 'coach',
    });
    await setDoc(doc(db, `teams/${TEAM}/chats/men`), chat('Men', ['group:men']));
    await setDoc(doc(db, `teams/${TEAM}/chats/picked`), chat('Picked', ['athlete:athlete2']));
    await setDoc(doc(db, `teams/${TEAM}/chats/news`), chat('News', ['team'], true));
    await setDoc(doc(db, `teams/${TEAM}/chats/men/messages/m1`), { text: 'Hi', senderID: 'coach', senderName: 'Coach' });
    await setDoc(doc(db, `teams/${OTHER_TEAM}`), { name: 'Other', joinCode: 'ZZZ999', createdBy: 'otherCoach' });
    await setDoc(doc(db, `teams/${OTHER_TEAM}/members/otherCoach`), { name: 'Other Coach', role: 'coach' });
  });
});

const as = (uid) => env.authenticatedContext(uid).firestore();

describe('accounts', () => {
  test("the account type can't be changed", async () => {
    await assertFails(updateDoc(doc(as('athlete'), 'users/athlete'), { role: 'coach' }));
    await assertSucceeds(updateDoc(doc(as('athlete'), 'users/athlete'), { name: 'New Name' }));
  });

  test('people can delete only their own account document', async () => {
    await assertFails(deleteDoc(doc(as('athlete'), 'users/coach')));
    await assertSucceeds(deleteDoc(doc(as('athlete'), 'users/athlete')));
  });
});

describe('joining', () => {
  test('an athlete joins with the current code', async () => {
    await assertSucceeds(setDoc(doc(as('newbie'), `teams/${TEAM}/members/newbie`), {
      name: 'New', role: 'athlete', eventGroupID: '', genderGroupID: '', joinCode: CODE,
    }));
  });

  test("an old or wrong code doesn't work", async () => {
    await assertFails(setDoc(doc(as('newbie'), `teams/${TEAM}/members/newbie`), {
      name: 'New', role: 'athlete', eventGroupID: '', genderGroupID: '', joinCode: 'OLD111',
    }));
  });

  test('nobody can join as a coach', async () => {
    await assertFails(setDoc(doc(as('newbie'), `teams/${TEAM}/members/newbie`), {
      name: 'New', role: 'coach', eventGroupID: '', genderGroupID: '', joinCode: CODE,
    }));
  });

  test('join codes can be looked up but not listed', async () => {
    await assertSucceeds(getDoc(doc(as('newbie'), `joinCodes/${CODE}`)));
    await assertFails(getDocs(collection(as('newbie'), 'joinCodes')));
  });
});

describe('groups', () => {
  test("an athlete can't change their own role or groups", async () => {
    const ref = doc(as('athlete'), `teams/${TEAM}/members/athlete`);
    await assertFails(updateDoc(ref, { role: 'coach' }));
    await assertFails(updateDoc(ref, { eventGroupID: 'longSprint' }));
    await assertFails(updateDoc(ref, { genderGroupID: 'women' }));
    await assertSucceeds(updateDoc(ref, { name: 'Renamed' }));
  });

  test('the coach assigns groups', async () => {
    await assertSucceeds(updateDoc(doc(as('coach'), `teams/${TEAM}/members/athlete`), { eventGroupID: 'longSprint' }));
  });
});

describe('logged times', () => {
  test('an athlete reads only their own times', async () => {
    await assertSucceeds(getDoc(doc(as('athlete'), `teams/${TEAM}/results/ownTime`)));
    await assertFails(getDoc(doc(as('athlete'), `teams/${TEAM}/results/otherTime`)));
    await assertSucceeds(getDocs(query(collection(as('athlete'), `teams/${TEAM}/results`), where('athleteID', '==', 'athlete'))));
    await assertFails(getDocs(collection(as('athlete'), `teams/${TEAM}/results`)));
  });

  test("an athlete can't change or delete a time the coach logged", async () => {
    const ref = doc(as('athlete'), `teams/${TEAM}/results/coachTime`);
    await assertFails(setDoc(ref, { athleteID: 'athlete', loggedByCoach: false, seconds: 10.0 }));
    await assertFails(deleteDoc(ref));
  });

  test("an athlete logs and deletes their own times, but can't pose as the coach", async () => {
    await assertSucceeds(setDoc(doc(as('athlete'), `teams/${TEAM}/results/new`), { athleteID: 'athlete', loggedByCoach: false, seconds: 11.9 }));
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/results/fake`), { athleteID: 'athlete', loggedByCoach: true, seconds: 11.9 }));
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/results/forOther`), { athleteID: 'athlete2', loggedByCoach: false, seconds: 11.9 }));
    await assertSucceeds(deleteDoc(doc(as('athlete'), `teams/${TEAM}/results/ownTime`)));
  });

  test("the coach reads and writes everyone's times", async () => {
    await assertSucceeds(getDocs(collection(as('coach'), `teams/${TEAM}/results`)));
    await assertSucceeds(setDoc(doc(as('coach'), `teams/${TEAM}/results/coachNew`), { athleteID: 'athlete2', loggedByCoach: true, seconds: 12.0 }));
  });
});

describe('the plan and Library', () => {
  test("athletes read the plan but can't change it", async () => {
    await assertSucceeds(getDoc(doc(as('athlete'), `teams/${TEAM}/workouts/w1`)));
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/workouts/w1`), { title: 'Changed' }));
  });

  test("only the coach sees the Library's saved workouts and weeks", async () => {
    await assertFails(getDoc(doc(as('athlete'), `teams/${TEAM}/templates/t1`)));
    await assertSucceeds(getDoc(doc(as('coach'), `teams/${TEAM}/templates/t1`)));
    await assertSucceeds(setDoc(doc(as('coach'), `teams/${TEAM}/templates/t2`), { name: 'Week 13' }));
  });
});

describe('other teams', () => {
  test("a coach from another team can't read or write this team", async () => {
    const db = as('otherCoach');
    await assertFails(getDoc(doc(db, `teams/${TEAM}`)));
    await assertFails(getDoc(doc(db, `teams/${TEAM}/workouts/w1`)));
    await assertFails(getDocs(collection(db, `teams/${TEAM}/results`)));
    await assertFails(setDoc(doc(db, `teams/${TEAM}/workouts/w2`), { title: 'Sneaky' }));
    await assertFails(updateDoc(doc(db, `teams/${TEAM}/members/athlete`), { eventGroupID: 'x' }));
  });

  test("someone signed out can't read anything", async () => {
    const db = env.unauthenticatedContext().firestore();
    await assertFails(getDoc(doc(db, `teams/${TEAM}`)));
    await assertFails(getDoc(doc(db, `joinCodes/${CODE}`)));
  });
});

describe('deleting accounts', () => {
  test("the coach who made the team deletes it; an athlete can't", async () => {
    await assertFails(deleteDoc(doc(as('athlete'), `teams/${TEAM}`)));
    await assertSucceeds(deleteDoc(doc(as('coach'), `teams/${TEAM}`)));
  });

  test('an athlete leaves the team', async () => {
    await assertSucceeds(deleteDoc(doc(as('athlete'), `teams/${TEAM}/members/athlete`)));
  });

  test("the coach deletes the team's data in batches, then the team", async () => {
    const db = as('coach');
    const batch = writeBatch(db);
    batch.delete(doc(db, `teams/${TEAM}/results/coachTime`));
    batch.delete(doc(db, `teams/${TEAM}/workouts/w1`));
    batch.delete(doc(db, `teams/${TEAM}/templates/t1`));
    batch.delete(doc(db, `joinCodes/${CODE}`));
    batch.delete(doc(db, `teams/${TEAM}/members/athlete`));
    await assertSucceeds(batch.commit());
    await assertSucceeds(deleteDoc(doc(db, `teams/${TEAM}`)));
    await assertSucceeds(deleteDoc(doc(db, `teams/${TEAM}/members/coach`)));
  });
});

describe('chats', () => {
  const tokens = (uid, groups) => ['team', ...groups.map((g) => `group:${g}`), `athlete:${uid}`];

  test('athletes see only the chats they are in, and can list them by audience', async () => {
    const db = as('athlete');
    await assertSucceeds(getDoc(doc(db, `teams/${TEAM}/chats/men`)));
    await assertFails(getDoc(doc(db, `teams/${TEAM}/chats/picked`)));
    await assertSucceeds(getDocs(query(collection(db, `teams/${TEAM}/chats`),
      where('audience', 'array-contains-any', tokens('athlete', ['shortSprint', 'men'])))));
    await assertFails(getDocs(collection(db, `teams/${TEAM}/chats`)));
    await assertSucceeds(getDoc(doc(as('athlete2'), `teams/${TEAM}/chats/picked`)));
  });

  test('only coaches make, change, and delete chats', async () => {
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/chats/new`), { name: 'Mine', audience: ['team'], isAnnouncement: false }));
    await assertFails(updateDoc(doc(as('athlete'), `teams/${TEAM}/chats/men`), { audience: ['team'] }));
    await assertSucceeds(setDoc(doc(as('coach'), `teams/${TEAM}/chats/new`), { name: 'New', audience: ['team'], isAnnouncement: false }));
    await assertSucceeds(deleteDoc(doc(as('coach'), `teams/${TEAM}/chats/men`)));
  });

  test('members read and post in open chats, as themselves', async () => {
    const db = as('athlete');
    await assertSucceeds(getDocs(collection(db, `teams/${TEAM}/chats/men/messages`)));
    await assertSucceeds(addDoc(collection(db, `teams/${TEAM}/chats/men/messages`), { text: 'Yo', senderID: 'athlete', senderName: 'Athlete' }));
    await assertFails(addDoc(collection(db, `teams/${TEAM}/chats/men/messages`), { text: 'Fake', senderID: 'coach', senderName: 'Coach' }));
    await assertFails(addDoc(collection(db, `teams/${TEAM}/chats/men/messages`), { text: '', senderID: 'athlete', senderName: 'Athlete' }));
    await assertSucceeds(updateDoc(doc(db, `teams/${TEAM}/chats/men`), { lastMessageText: 'Yo', lastSenderName: 'Athlete', lastSenderID: 'athlete', lastMessageAt: new Date() }));
    await assertFails(updateDoc(doc(db, `teams/${TEAM}/chats/men`), { lastMessageText: 'Yo', lastSenderID: 'coach' }));
  });

  test("outsiders can't read or post", async () => {
    await assertFails(getDocs(collection(as('athlete2'), `teams/${TEAM}/chats/men/messages`)));
    await assertFails(addDoc(collection(as('athlete2'), `teams/${TEAM}/chats/men/messages`), { text: 'Hi', senderID: 'athlete2', senderName: 'A2' }));
    await assertFails(getDocs(collection(as('otherCoach'), `teams/${TEAM}/chats/men/messages`)));
  });

  test('only coaches post in announcement chats; everyone reads them', async () => {
    await assertSucceeds(getDocs(collection(as('athlete'), `teams/${TEAM}/chats/news/messages`)));
    await assertFails(addDoc(collection(as('athlete'), `teams/${TEAM}/chats/news/messages`), { text: 'Hi', senderID: 'athlete', senderName: 'Athlete' }));
    await assertFails(updateDoc(doc(as('athlete'), `teams/${TEAM}/chats/news`), { lastMessageText: 'Hi', lastSenderID: 'athlete' }));
    await assertSucceeds(addDoc(collection(as('coach'), `teams/${TEAM}/chats/news/messages`), { text: 'Meet at 3', senderID: 'coach', senderName: 'Coach' }));
  });

  test("messages can't be edited; senders and coaches delete them", async () => {
    await assertFails(updateDoc(doc(as('coach'), `teams/${TEAM}/chats/men/messages/m1`), { text: 'Changed' }));
    await assertFails(deleteDoc(doc(as('athlete'), `teams/${TEAM}/chats/men/messages/m1`)));
    await assertSucceeds(deleteDoc(doc(as('coach'), `teams/${TEAM}/chats/men/messages/m1`)));
  });

  test('people mark only their own reads, and members see everyone\'s', async () => {
    await assertSucceeds(setDoc(doc(as('athlete'), `teams/${TEAM}/chats/men/reads/athlete`), { name: 'Athlete', readAt: new Date() }));
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/chats/men/reads/coach`), { name: 'Coach', readAt: new Date() }));
    await assertFails(setDoc(doc(as('athlete2'), `teams/${TEAM}/chats/men/reads/athlete2`), { name: 'A2', readAt: new Date() }));
    await assertSucceeds(getDocs(collection(as('coach'), `teams/${TEAM}/chats/men/reads`)));
  });
});
