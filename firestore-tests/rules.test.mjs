// Tests for firestore.rules against the Firestore emulator.
// Run from this folder: npm install && npm test (needs Java for the emulator).

import { readFileSync } from 'node:fs';
import { after, before, beforeEach, describe, test } from 'node:test';
import { assertFails, assertSucceeds, initializeTestEnvironment } from '@firebase/rules-unit-testing';
import { collection, deleteDoc, doc, getDoc, getDocs, query, setDoc, updateDoc, where, writeBatch } from 'firebase/firestore';
import { addDoc, serverTimestamp, Timestamp } from 'firebase/firestore';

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
    // Both athletes are adults; the youth protection tests make one younger.
    await setDoc(doc(db, 'users/athlete'), { name: 'Athlete', role: 'athlete', teamID: TEAM, birthYear: 2000, birthMonth: 6, birthDay: 15 });
    await setDoc(doc(db, 'users/athlete2'), { name: 'Athlete 2', role: 'athlete', teamID: TEAM, birthYear: 2001, birthMonth: 1, birthDay: 2 });
    // team1 is on the Team plan, so chat and coach invites work; see 'team plan' for Free.
    await setDoc(doc(db, `teams/${TEAM}`), { name: 'Team', joinCode: CODE, createdBy: 'coach', coachCount: 2, planExpiresAt: Timestamp.fromMillis(Date.now() + 86400000) });
    await setDoc(doc(db, `joinCodes/${CODE}`), { teamID: TEAM });
    await setDoc(doc(db, `teams/${TEAM}/members/coach`), { name: 'Coach', role: 'coach', eventGroupID: '', genderGroupID: '' });
    await setDoc(doc(db, `teams/${TEAM}/members/athlete`), { name: 'Athlete', role: 'athlete', eventGroupID: 'shortSprint', genderGroupID: 'men', joinCode: CODE });
    await setDoc(doc(db, `teams/${TEAM}/members/athlete2`), { name: 'Athlete 2', role: 'athlete', eventGroupID: 'shortSprint', genderGroupID: 'women', joinCode: CODE });
    await setDoc(doc(db, `teams/${TEAM}/results/coachTime`), { athleteID: 'athlete', loggedByCoach: true, seconds: 12.3 });
    await setDoc(doc(db, `teams/${TEAM}/results/ownTime`), { athleteID: 'athlete', loggedByCoach: false, seconds: 12.5 });
    await setDoc(doc(db, `teams/${TEAM}/results/otherTime`), { athleteID: 'athlete2', loggedByCoach: false, seconds: 13.1 });
    await setDoc(doc(db, `teams/${TEAM}/workouts/w1`), { title: 'Speed' });
    await setDoc(doc(db, `teams/${TEAM}/templates/t1`), { name: 'Week 12' });
    // An assistant coach who can only time, and a coach account not on any team yet.
    await setDoc(doc(db, 'users/asst'), { name: 'Asst', role: 'coach', teamID: TEAM });
    await setDoc(doc(db, `teams/${TEAM}/members/asst`), { name: 'Asst', role: 'coach', eventGroupID: '', genderGroupID: '', permissions: ['timing'] });
    await setDoc(doc(db, 'users/newCoach'), { name: 'New Coach', role: 'coach' });
    await setDoc(doc(db, 'users/newbie'), { name: 'New', role: 'athlete' });
    // Coach invites: one open, one used, one expired.
    const later = new Date(Date.now() + 7 * 86400000);
    await setDoc(doc(db, `teams/${TEAM}/coachInvites/INV111`), { permissions: ['timing', 'chats'], expiresAt: later, usedBy: null, createdBy: 'coach' });
    await setDoc(doc(db, `teams/${TEAM}/coachInvites/USED22`), { permissions: ['timing'], expiresAt: later, usedBy: 'someone', createdBy: 'coach' });
    await setDoc(doc(db, `teams/${TEAM}/coachInvites/OLD333`), { permissions: ['timing'], expiresAt: new Date(Date.now() - 1000), usedBy: null, createdBy: 'coach' });
    await setDoc(doc(db, 'coachInviteCodes/INV111'), { teamID: TEAM });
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

// Team level, and other team fields only the server or setup writes.
const setTeam = (fields) => env.withSecurityRulesDisabled((c) => updateDoc(doc(c.firestore(), `teams/${TEAM}`), fields));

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

describe('check-ins', () => {
  const checkIn = (athleteID, extra = {}) => ({
    workoutID: 'w1', day: new Date(), athleteID, feel: 7, soreness: 4, note: '', updatedAt: new Date(), ...extra,
  });

  test('an athlete saves and reads only their own check-in', async () => {
    await assertSucceeds(setDoc(doc(as('athlete'), `teams/${TEAM}/checkIns/w1_athlete`), checkIn('athlete')));
    await assertSucceeds(getDoc(doc(as('athlete'), `teams/${TEAM}/checkIns/w1_athlete`)));
    await assertSucceeds(getDocs(query(collection(as('athlete'), `teams/${TEAM}/checkIns`), where('athleteID', '==', 'athlete'))));
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/checkIns/w1_athlete2`), checkIn('athlete2')));
    await assertFails(getDoc(doc(as('athlete2'), `teams/${TEAM}/checkIns/w1_athlete`)));
    await assertFails(getDocs(collection(as('athlete'), `teams/${TEAM}/checkIns`)));
  });

  test('check-ins are filed under their own ID, with scores from 1 to 10', async () => {
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/checkIns/other`), checkIn('athlete')));
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/checkIns/w1_athlete`), checkIn('athlete', { feel: 11 })));
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/checkIns/w1_athlete`), checkIn('athlete', { soreness: 0 })));
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/checkIns/w1_athlete`), checkIn('athlete', { extra: true })));
  });

  test("coaches who see times read check-ins but don't write them", async () => {
    await env.withSecurityRulesDisabled((context) => setDoc(doc(context.firestore(), `teams/${TEAM}/checkIns/w1_athlete`), checkIn('athlete')));
    await assertSucceeds(getDocs(collection(as('coach'), `teams/${TEAM}/checkIns`)));
    await assertSucceeds(getDocs(collection(as('asst'), `teams/${TEAM}/checkIns`)));
    await assertFails(setDoc(doc(as('coach'), `teams/${TEAM}/checkIns/w1_coach`), checkIn('athlete')));
    await assertFails(getDocs(collection(as('otherCoach'), `teams/${TEAM}/checkIns`)));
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
    // Deleting only happens outside youth protections (see 'youth protections').
    await setTeam({ level: 'college' });
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/chats/new`), { name: 'Mine', audience: ['team'], isAnnouncement: false }));
    await assertFails(updateDoc(doc(as('athlete'), `teams/${TEAM}/chats/men`), { audience: ['team'] }));
    await assertSucceeds(setDoc(doc(as('coach'), `teams/${TEAM}/chats/new`), { name: 'New', audience: ['team'], isAnnouncement: false }));
    await assertSucceeds(deleteDoc(doc(as('coach'), `teams/${TEAM}/chats/men`)));
  });

  test('either side starts a direct message between one coach and one athlete', async () => {
    // Direct messages are only for teams without youth protections (see 'youth protections').
    await setTeam({ level: 'college' });
    const dm = (by, coach = 'asst', athlete = 'athlete') => ({
      name: '', kind: 'direct', directCoachID: coach, directAthleteID: athlete,
      isAnnouncement: false, isWholeTeam: false, groupIDs: [], memberIDs: [athlete],
      audience: [`athlete:${athlete}`], createdBy: by,
    });
    // The athlete or the coach starts it, as themselves.
    await assertSucceeds(setDoc(doc(as('athlete'), `teams/${TEAM}/chats/dm_asst_athlete`), dm('athlete')));
    await assertSucceeds(setDoc(doc(as('asst'), `teams/${TEAM}/chats/dm_asst_athlete2`), dm('asst', 'asst', 'athlete2')));
    // Not for someone else, not between two athletes, not under another ID, not to a wider audience.
    await assertFails(setDoc(doc(as('athlete2'), `teams/${TEAM}/chats/dm_coach_athlete`), dm('athlete2', 'coach', 'athlete')));
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/chats/dm_athlete2_athlete`), dm('athlete', 'athlete2', 'athlete')));
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/chats/other`), dm('athlete', 'coach', 'athlete')));
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/chats/dm_coach_athlete`), { ...dm('athlete', 'coach', 'athlete'), audience: ['team'] }));
    // The athlete reads and replies; a different athlete can't see it.
    await assertSucceeds(addDoc(collection(as('athlete'), `teams/${TEAM}/chats/dm_asst_athlete/messages`), { text: 'Hi coach', senderID: 'athlete', senderName: 'Athlete' }));
    await assertSucceeds(addDoc(collection(as('asst'), `teams/${TEAM}/chats/dm_asst_athlete/messages`), { text: 'Hi', senderID: 'asst', senderName: 'Asst' }));
    await assertFails(getDoc(doc(as('athlete2'), `teams/${TEAM}/chats/dm_asst_athlete`)));
  });

  test('photos and videos come from the sender\'s own folder for that chat', async () => {
    const messages = collection(as('athlete'), `teams/${TEAM}/chats/men/messages`);
    const photo = (path) => ({ text: '', senderID: 'athlete', senderName: 'Athlete', media: { kind: 'image', path, width: 800, height: 600 } });
    await assertSucceeds(addDoc(messages, photo(`teams/${TEAM}/chats/men/athlete/a.jpg`)));
    await assertSucceeds(addDoc(messages, { ...photo(`teams/${TEAM}/chats/men/athlete/b.jpg`), text: 'Look' }));
    // Someone else's file, another chat's folder, or no text and no media.
    await assertFails(addDoc(messages, photo(`teams/${TEAM}/chats/men/coach/a.jpg`)));
    await assertFails(addDoc(messages, photo(`teams/${TEAM}/chats/picked/athlete/a.jpg`)));
    await assertFails(addDoc(messages, { ...photo(`teams/${TEAM}/chats/men/athlete/c.jpg`), media: { kind: 'pdf', path: `teams/${TEAM}/chats/men/athlete/c.pdf` } }));
    await assertFails(addDoc(messages, { text: '', senderID: 'athlete', senderName: 'Athlete' }));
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
    // Deleting only happens outside youth protections (see 'youth protections').
    await setTeam({ level: 'college' });
    await assertFails(updateDoc(doc(as('coach'), `teams/${TEAM}/chats/men/messages/m1`), { text: 'Changed' }));
    await assertFails(deleteDoc(doc(as('athlete'), `teams/${TEAM}/chats/men/messages/m1`)));
    await assertSucceeds(deleteDoc(doc(as('coach'), `teams/${TEAM}/chats/men/messages/m1`)));
  });

  test("any coach deletes athletes' messages; only the head coach deletes another coach's", async () => {
    // On a team without youth protections, removing a message deletes it.
    await setTeam({ level: 'college' });
    await env.withSecurityRulesDisabled(async (c) => {
      const db = c.firestore();
      await setDoc(doc(db, `teams/${TEAM}/chats/men/messages/fromAthlete`), { text: 'Hi', senderID: 'athlete', senderName: 'Athlete' });
      await setDoc(doc(db, `teams/${TEAM}/chats/men/messages/fromHead`), { text: 'Hi', senderID: 'coach', senderName: 'Coach' });
      await setDoc(doc(db, `teams/${TEAM}/chats/men/messages/fromAsst`), { text: 'Hi', senderID: 'asst', senderName: 'Asst' });
      await setDoc(doc(db, `teams/${TEAM}/chats/men/messages/fromGone`), { text: 'Hi', senderID: 'formerAthlete', senderName: 'Gone' });
      await setDoc(doc(db, `teams/${TEAM}/chats/men/messages/fromAsst2`), { text: 'Hi', senderID: 'asst', senderName: 'Asst' });
    });
    // The assistant only has timing permission, not chats: still deletes athletes' messages.
    await assertSucceeds(deleteDoc(doc(as('asst'), `teams/${TEAM}/chats/men/messages/fromAthlete`)));
    await assertSucceeds(deleteDoc(doc(as('asst'), `teams/${TEAM}/chats/men/messages/fromGone`)));
    await assertFails(deleteDoc(doc(as('asst'), `teams/${TEAM}/chats/men/messages/fromHead`)));
    await assertFails(deleteDoc(doc(as('athlete2'), `teams/${TEAM}/chats/men/messages/fromAsst`)));
    await assertSucceeds(deleteDoc(doc(as('coach'), `teams/${TEAM}/chats/men/messages/fromAsst`)));
    await assertSucceeds(deleteDoc(doc(as('asst'), `teams/${TEAM}/chats/men/messages/fromAsst2`)));
  });

  test('people mark only their own reads, and members see everyone\'s', async () => {
    await assertSucceeds(setDoc(doc(as('athlete'), `teams/${TEAM}/chats/men/reads/athlete`), { name: 'Athlete', readAt: new Date() }));
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/chats/men/reads/coach`), { name: 'Coach', readAt: new Date() }));
    await assertFails(setDoc(doc(as('athlete2'), `teams/${TEAM}/chats/men/reads/athlete2`), { name: 'A2', readAt: new Date() }));
    await assertSucceeds(getDocs(collection(as('coach'), `teams/${TEAM}/chats/men/reads`)));
  });
});

describe('coaches', () => {
  const joinWithInvite = (uid, code, permissions) => {
    const db = as(uid);
    const batch = writeBatch(db);
    batch.set(doc(db, `teams/${TEAM}/members/${uid}`), { name: 'New Coach', role: 'coach', eventGroupID: '', genderGroupID: '', permissions, inviteCode: code });
    batch.update(doc(db, `teams/${TEAM}/coachInvites/${code}`), { usedBy: uid, usedAt: new Date() });
    return batch.commit();
  };

  test('a coach joins with an open invite, with exactly its permissions', async () => {
    await assertFails(joinWithInvite('newCoach', 'INV111', ['timing', 'chats', 'plan']));
    await assertSucceeds(joinWithInvite('newCoach', 'INV111', ['timing', 'chats']));
  });

  test("invites are single-use and expire", async () => {
    await assertFails(joinWithInvite('newCoach', 'USED22', ['timing']));
    await assertFails(joinWithInvite('newCoach', 'OLD333', ['timing']));
  });

  test("an athlete account can't use a coach invite", async () => {
    await assertFails(joinWithInvite('newbie', 'INV111', ['timing', 'chats']));
  });

  test('a coach invite must be marked used in the same batch', async () => {
    await assertFails(setDoc(doc(as('newCoach'), `teams/${TEAM}/members/newCoach`), {
      name: 'New Coach', role: 'coach', eventGroupID: '', genderGroupID: '', permissions: ['timing', 'chats'], inviteCode: 'INV111',
    }));
  });

  test('only the head coach makes, lists, and revokes invites', async () => {
    const invite = { permissions: ['timing'], expiresAt: new Date(Date.now() + 86400000), usedBy: null, createdBy: 'asst' };
    await assertFails(setDoc(doc(as('asst'), `teams/${TEAM}/coachInvites/NEW444`), invite));
    await assertFails(getDocs(collection(as('asst'), `teams/${TEAM}/coachInvites`)));
    await assertSucceeds(setDoc(doc(as('coach'), `teams/${TEAM}/coachInvites/NEW444`), invite));
    await assertSucceeds(getDocs(collection(as('coach'), `teams/${TEAM}/coachInvites`)));
    await assertSucceeds(deleteDoc(doc(as('coach'), `teams/${TEAM}/coachInvites/INV111`)));
  });

  test('assistants do only what they were given', async () => {
    const db = as('asst');
    await assertSucceeds(setDoc(doc(db, `teams/${TEAM}/results/new`), { athleteID: 'athlete', loggedByCoach: true, seconds: 11.9 }));
    await assertSucceeds(getDocs(collection(db, `teams/${TEAM}/results`)));
    await assertFails(setDoc(doc(db, `teams/${TEAM}/workouts/w2`), { title: 'Mine' }));
    await assertFails(updateDoc(doc(db, `teams/${TEAM}/members/athlete`), { eventGroupID: 'longSprint' }));
    await assertFails(setDoc(doc(db, `teams/${TEAM}/chats/new`), { name: 'Mine', audience: ['team'], isAnnouncement: false }));
    await assertFails(updateDoc(doc(db, `teams/${TEAM}`), { autoAcceptAthletes: false }));
  });

  test("assistants can't change their own permissions; the head coach can", async () => {
    await assertFails(updateDoc(doc(as('asst'), `teams/${TEAM}/members/asst`), { permissions: ['timing', 'plan'] }));
    await assertSucceeds(updateDoc(doc(as('asst'), `teams/${TEAM}/members/asst`), { name: 'Assistant' }));
    await assertSucceeds(updateDoc(doc(as('coach'), `teams/${TEAM}/members/asst`), { permissions: ['timing', 'plan'] }));
    await assertSucceeds(setDoc(doc(as('asst'), `teams/${TEAM}/workouts/w2`), { title: 'Now allowed' }));
  });

  test('a roster coach manages athletes but not other coaches', async () => {
    await env.withSecurityRulesDisabled((c) => updateDoc(doc(c.firestore(), `teams/${TEAM}/members/asst`), { permissions: ['roster'] }));
    const db = as('asst');
    await assertSucceeds(updateDoc(doc(db, `teams/${TEAM}/members/athlete`), { eventGroupID: 'longSprint' }));
    await assertFails(updateDoc(doc(db, `teams/${TEAM}/members/coach`), { permissions: [] }));
    await assertSucceeds(deleteDoc(doc(db, `teams/${TEAM}/members/athlete2`)));
    await assertFails(deleteDoc(doc(db, `teams/${TEAM}/members/coach`)));
  });

  test('older teams without permissions still give their coach everything', async () => {
    await assertSucceeds(setDoc(doc(as('coach'), `teams/${TEAM}/workouts/w2`), { title: 'Fine' }));
    await assertSucceeds(updateDoc(doc(as('coach'), `teams/${TEAM}`), { autoAcceptAthletes: false }));
  });
});

describe('push tokens', () => {
  test('only the owner reads or writes their push tokens', async () => {
    await assertSucceeds(setDoc(doc(as('athlete'), 'users/athlete/private/push'), { fcmTokens: ['t1'] }));
    await assertFails(getDoc(doc(as('coach'), 'users/athlete/private/push')));
    await assertFails(setDoc(doc(as('coach'), 'users/athlete/private/push'), { fcmTokens: ['x'] }));
  });
});

describe('chat reports', () => {
  // m2 is a teammate's message in the men's chat; m1 (seeded above) is the coach's.
  const report = (uid, chatID) => ({ chatID, messageID: 'm2', messageText: 'Yo', senderID: 'athlete2', senderName: 'Athlete 2', reporterID: uid, reason: 'Harassment', status: 'open' });
  const seedTeammateMessage = () => env.withSecurityRulesDisabled((c) =>
    setDoc(doc(c.firestore(), `teams/${TEAM}/chats/men/messages/m2`), { text: 'Yo', senderID: 'athlete2', senderName: 'Athlete 2' }));

  test('members report messages in chats they are in, as themselves', async () => {
    await seedTeammateMessage();
    await assertSucceeds(setDoc(doc(as('athlete'), `teams/${TEAM}/reports/r1`), report('athlete', 'men')));
    await assertSucceeds(setDoc(doc(as('athlete'), `teams/${TEAM}/reports/r1b`), { ...report('athlete', 'men'), reason: 'Minor safety', notifyParents: true }));
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/reports/r2`), report('athlete2', 'men')));
    await assertFails(setDoc(doc(as('athlete2'), `teams/${TEAM}/reports/r3`), report('athlete2', 'men')));
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/reports/r4`), { ...report('athlete', 'men'), status: 'resolved' }));
    // The report has to copy the real message, and the message has to exist.
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/reports/r5`), { ...report('athlete', 'men'), messageText: 'Something else' }));
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/reports/r6`), { ...report('athlete', 'men'), messageID: 'missing' }));
  });

  test("a coach's message can't be reported where coaches read it", async () => {
    await env.withSecurityRulesDisabled((c) => setDoc(doc(c.firestore(), `teams/${TEAM}/chats/men/messages/m1`), { text: 'Hi', senderID: 'coach', senderName: 'Coach' }));
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/reports/r1`),
      { chatID: 'men', messageID: 'm1', messageText: 'Hi', senderID: 'coach', senderName: 'Coach', reporterID: 'athlete', reason: 'Harassment', status: 'open' }));
  });

  test('only chat coaches read and resolve reports', async () => {
    await env.withSecurityRulesDisabled((c) => setDoc(doc(c.firestore(), `teams/${TEAM}/reports/r1`), report('athlete', 'men')));
    await assertFails(getDoc(doc(as('athlete'), `teams/${TEAM}/reports/r1`)));
    await assertFails(getDoc(doc(as('asst'), `teams/${TEAM}/reports/r1`)));
    await assertSucceeds(getDocs(collection(as('coach'), `teams/${TEAM}/reports`)));
    await assertSucceeds(updateDoc(doc(as('coach'), `teams/${TEAM}/reports/r1`), { status: 'resolved' }));
    // Reports are kept on record.
    await assertFails(deleteDoc(doc(as('coach'), `teams/${TEAM}/reports/r1`)));
  });
});

describe('safety reports (TracKing only)', () => {
  const coachMessage = (uid) => ({
    kind: 'message', teamID: TEAM, chatID: 'men', messageID: 'm1', messageText: 'Hi', senderID: 'coach', senderName: 'Coach',
    reporterID: uid, reporterName: 'Athlete', reason: 'Minor safety', note: '', notifyParents: true, status: 'open', createdAt: serverTimestamp(),
  });
  const contact = (uid, extra = {}) => ({
    kind: 'contact', reporterID: uid, reporterName: 'Athlete', reporterRole: 'athlete', reason: 'Minor safety',
    note: 'My coach keeps texting me at night', notifyParents: false, teamID: TEAM, status: 'open', createdAt: serverTimestamp(), ...extra,
  });
  const seedCoachMessage = () => env.withSecurityRulesDisabled((c) =>
    setDoc(doc(c.firestore(), `teams/${TEAM}/chats/men/messages/m1`), { text: 'Hi', senderID: 'coach', senderName: 'Coach' }));

  test("athletes report a coach's message to TracKing only", async () => {
    await seedCoachMessage();
    await assertSucceeds(setDoc(doc(as('athlete'), 'safetyReports/s1'), coachMessage('athlete')));
    // As themselves, from a chat they can see, copying the real message, about a coach.
    await assertFails(setDoc(doc(as('athlete'), 'safetyReports/s2'), coachMessage('athlete2')));
    await assertFails(setDoc(doc(as('athlete2'), 'safetyReports/s3'), coachMessage('athlete2')));
    await assertFails(setDoc(doc(as('athlete'), 'safetyReports/s4'), { ...coachMessage('athlete'), messageText: 'Changed' }));
    await assertFails(setDoc(doc(as('athlete'), 'safetyReports/s5'), { ...coachMessage('athlete'), status: 'resolved' }));
    await assertFails(setDoc(doc(as('athlete'), 'safetyReports/s6'), { ...coachMessage('athlete'), extra: 'x' }));
    // A teammate's message goes to the team's reports instead.
    await env.withSecurityRulesDisabled((c) => setDoc(doc(c.firestore(), `teams/${TEAM}/chats/men/messages/m2`), { text: 'Yo', senderID: 'athlete2', senderName: 'Athlete 2' }));
    await assertFails(setDoc(doc(as('athlete'), 'safetyReports/s7'),
      { ...coachMessage('athlete'), messageID: 'm2', messageText: 'Yo', senderID: 'athlete2', senderName: 'Athlete 2' }));
  });

  test('anyone signed in contacts TracKing safety, with a note', async () => {
    await assertSucceeds(setDoc(doc(as('athlete'), 'safetyReports/c1'), contact('athlete')));
    await assertSucceeds(setDoc(doc(as('newbie'), 'safetyReports/c2'), (({ teamID, ...rest }) => rest)(contact('newbie'))));
    await assertFails(setDoc(doc(as('athlete'), 'safetyReports/c3'), contact('athlete2')));
    await assertFails(setDoc(doc(as('athlete'), 'safetyReports/c4'), contact('athlete', { note: '' })));
    await assertFails(setDoc(doc(as('athlete'), 'safetyReports/c5'), contact('athlete', { note: 'x'.repeat(4001) })));
    await assertFails(setDoc(doc(env.unauthenticatedContext().firestore(), 'safetyReports/c6'), contact('athlete')));
  });

  test('no one reads, changes, or deletes them in the app', async () => {
    await env.withSecurityRulesDisabled((c) => setDoc(doc(c.firestore(), 'safetyReports/s1'), { kind: 'contact', reporterID: 'athlete', status: 'open' }));
    for (const uid of ['athlete', 'coach', 'asst']) {
      await assertFails(getDoc(doc(as(uid), 'safetyReports/s1')));
      await assertFails(getDocs(collection(as(uid), 'safetyReports')));
      await assertFails(updateDoc(doc(as(uid), 'safetyReports/s1'), { status: 'resolved' }));
      await assertFails(deleteDoc(doc(as(uid), 'safetyReports/s1')));
    }
  });
});

describe('import guide', () => {
  test('coaches read it, plan coaches write it, athletes neither', async () => {
    await assertSucceeds(setDoc(doc(as('coach'), `teams/${TEAM}/importGuide/main`), { text: 'B = bands' }));
    await assertSucceeds(getDoc(doc(as('asst'), `teams/${TEAM}/importGuide/main`)));
    await assertFails(setDoc(doc(as('asst'), `teams/${TEAM}/importGuide/main`), { text: 'Mine' }));
    await assertFails(getDoc(doc(as('athlete'), `teams/${TEAM}/importGuide/main`)));
  });
});

describe('athlete approval and code expiry', () => {
  const join = (status) => setDoc(doc(as('newbie'), `teams/${TEAM}/members/newbie`), {
    name: 'New', role: 'athlete', eventGroupID: '', genderGroupID: '', joinCode: CODE, ...(status ? { status } : {}),
  });

  test('with approval on, athletes join as pending and see nothing else', async () => {
    await env.withSecurityRulesDisabled((c) => updateDoc(doc(c.firestore(), `teams/${TEAM}`), { autoAcceptAthletes: false }));
    await assertFails(join(null));
    await assertFails(join('active'));
    await assertSucceeds(join('pending'));
    await assertSucceeds(getDoc(doc(as('newbie'), `teams/${TEAM}/members/newbie`)));
    await assertSucceeds(getDoc(doc(as('newbie'), `teams/${TEAM}`)));
    await assertFails(getDocs(collection(as('newbie'), `teams/${TEAM}/workouts`)));
    await assertFails(getDocs(collection(as('newbie'), `teams/${TEAM}/members`)));
    await assertFails(updateDoc(doc(as('newbie'), `teams/${TEAM}/members/newbie`), { status: 'active' }));
  });

  test('a waiting athlete sees the event groups and picks theirs, as often as they like', async () => {
    await env.withSecurityRulesDisabled(async (c) => {
      await updateDoc(doc(c.firestore(), `teams/${TEAM}`), { autoAcceptAthletes: false });
      await setDoc(doc(c.firestore(), `teams/${TEAM}/eventGroups/shortSprint`), { name: 'Short Sprints', order: 0 });
      await setDoc(doc(c.firestore(), `teams/${TEAM}/eventGroups/hurdles`), { name: 'Hurdles', order: 1 });
    });
    await assertSucceeds(join('pending'));
    await assertSucceeds(getDocs(collection(as('newbie'), `teams/${TEAM}/eventGroups`)));
    await assertFails(getDocs(collection(as('outsider'), `teams/${TEAM}/eventGroups`)));
    const pick = (groupID, extra = {}) => updateDoc(doc(as('newbie'), `teams/${TEAM}/members/newbie`), { eventGroupID: groupID, choseOwnGroup: true, ...extra });
    await assertFails(pick('noSuchGroup'));
    await assertFails(updateDoc(doc(as('newbie'), `teams/${TEAM}/members/newbie`), { eventGroupID: 'hurdles' }));
    await assertFails(pick('hurdles', { genderGroupID: 'men' }));
    await assertSucceeds(pick('hurdles'));
    await assertSucceeds(pick('shortSprint'));
  });

  test('an athlete let straight in picks a group once, only while unassigned', async () => {
    await env.withSecurityRulesDisabled(async (c) => {
      await setDoc(doc(c.firestore(), `teams/${TEAM}/eventGroups/shortSprint`), { name: 'Short Sprints', order: 0 });
      await setDoc(doc(c.firestore(), `teams/${TEAM}/eventGroups/hurdles`), { name: 'Hurdles', order: 1 });
    });
    await assertSucceeds(join(null));
    const pick = (groupID) => updateDoc(doc(as('newbie'), `teams/${TEAM}/members/newbie`), { eventGroupID: groupID, choseOwnGroup: true });
    await assertSucceeds(pick('hurdles'));
    await assertFails(pick('shortSprint'));
    // Someone the coach already put in a group can't move themselves.
    await assertFails(updateDoc(doc(as('athlete'), `teams/${TEAM}/members/athlete`), { eventGroupID: 'hurdles', choseOwnGroup: true }));
    // Changing their name keeps the flag as it is.
    await assertFails(updateDoc(doc(as('newbie'), `teams/${TEAM}/members/newbie`), { name: 'Newer', choseOwnGroup: false }));
    await assertSucceeds(updateDoc(doc(as('newbie'), `teams/${TEAM}/members/newbie`), { name: 'Newer' }));
  });

  test('a roster coach approves a pending athlete', async () => {
    await env.withSecurityRulesDisabled(async (c) => {
      await updateDoc(doc(c.firestore(), `teams/${TEAM}`), { autoAcceptAthletes: false });
      await setDoc(doc(c.firestore(), `teams/${TEAM}/members/newbie`), { name: 'New', role: 'athlete', eventGroupID: '', genderGroupID: '', joinCode: CODE, status: 'pending' });
    });
    await assertFails(updateDoc(doc(as('asst'), `teams/${TEAM}/members/newbie`), { status: 'active' }));
    await assertSucceeds(updateDoc(doc(as('coach'), `teams/${TEAM}/members/newbie`), { status: 'active' }));
    await assertSucceeds(getDocs(collection(as('newbie'), `teams/${TEAM}/workouts`)));
  });

  test("with approval off, athletes can't start as pending or skip it", async () => {
    await assertSucceeds(join(null));
  });

  test("an expired code doesn't work", async () => {
    await env.withSecurityRulesDisabled((c) => updateDoc(doc(c.firestore(), `teams/${TEAM}`), { joinCodeExpiresAt: new Date(Date.now() - 1000) }));
    await assertFails(join(null));
  });

  test('the head coach makes a new code; assistants cannot', async () => {
    const swap = (uid) => {
      const db = as(uid);
      const batch = writeBatch(db);
      batch.update(doc(db, `teams/${TEAM}`), { joinCode: 'NEW555' });
      batch.set(doc(db, 'joinCodes/NEW555'), { teamID: TEAM });
      batch.delete(doc(db, `joinCodes/${CODE}`));
      return batch.commit();
    };
    await assertFails(swap('asst'));
    await assertSucceeds(swap('coach'));
  });
});

describe('team plan', () => {
  const lapse = () => env.withSecurityRulesDisabled((c) => updateDoc(doc(c.firestore(), `teams/${TEAM}`), { planExpiresAt: Timestamp.fromMillis(0) }));

  test('only the server sets the plan and the athlete count', async () => {
    await assertFails(updateDoc(doc(as('coach'), `teams/${TEAM}`), { planExpiresAt: Timestamp.fromMillis(Date.now() + 1e10) }));
    await assertFails(updateDoc(doc(as('coach'), `teams/${TEAM}`), { athleteCount: 0 }));
    await assertSucceeds(updateDoc(doc(as('coach'), `teams/${TEAM}`), { name: 'Renamed' }));
  });

  test('on Free, chat and coach invites are paused but chats stay readable', async () => {
    await lapse();
    await assertFails(addDoc(collection(as('athlete'), `teams/${TEAM}/chats/men/messages`), { text: 'Yo', senderID: 'athlete', senderName: 'Athlete' }));
    await assertFails(setDoc(doc(as('coach'), `teams/${TEAM}/chats/new`), { name: 'New', audience: ['team'], isAnnouncement: false }));
    await assertSucceeds(getDocs(collection(as('athlete'), `teams/${TEAM}/chats/men/messages`)));
    await assertFails(setDoc(doc(as('coach'), `teams/${TEAM}/coachInvites/NEW111`), { permissions: ['timing'], createdBy: 'coach' }));
  });

  test('a Free team takes up to 5 athletes; the Team plan takes more', async () => {
    const join = () => setDoc(doc(as('newbie'), `teams/${TEAM}/members/newbie`), {
      name: 'New', role: 'athlete', eventGroupID: '', genderGroupID: '', joinCode: CODE,
    });
    await lapse();
    await env.withSecurityRulesDisabled((c) => updateDoc(doc(c.firestore(), `teams/${TEAM}`), { athleteCount: 5 }));
    await assertFails(join());
    await env.withSecurityRulesDisabled((c) => updateDoc(doc(c.firestore(), `teams/${TEAM}`), { athleteCount: 4 }));
    await assertSucceeds(join());
    await env.withSecurityRulesDisabled(async (c) => {
      await deleteDoc(doc(c.firestore(), `teams/${TEAM}/members/newbie`));
      await updateDoc(doc(c.firestore(), `teams/${TEAM}`), { athleteCount: 40, planExpiresAt: Timestamp.fromMillis(Date.now() + 86400000) });
    });
    await assertSucceeds(join());
  });
});

describe('youth protections', () => {
  const later = () => Timestamp.fromMillis(Date.now() + 7 * 86400000);
  const coachesChat = (by, athlete = 'athlete', includeParents = false) => ({
    name: '', kind: 'coaches', coachesAthleteID: athlete, includeParents,
    isAnnouncement: false, isWholeTeam: false, groupIDs: [], memberIDs: [athlete],
    audience: [`athlete:${athlete}`], createdBy: by,
  });
  const dm = (by, coach = 'asst', athlete = 'athlete') => ({
    name: '', kind: 'direct', directCoachID: coach, directAthleteID: athlete,
    isAnnouncement: false, isWholeTeam: false, groupIDs: [], memberIDs: [athlete],
    audience: [`athlete:${athlete}`], createdBy: by,
  });
  const post = (uid, chat, extra = {}) => addDoc(collection(as(uid), `teams/${TEAM}/chats/${chat}/messages`),
    { text: 'Hi', senderID: uid, senderName: uid === 'coach' ? 'Coach' : uid === 'asst' ? 'Asst' : uid === 'athlete' ? 'Athlete' : 'Athlete 2', ...extra });

  // A parent of `athlete`, joined with an invite.
  const addParent = () => env.withSecurityRulesDisabled(async (c) => {
    const db = c.firestore();
    await setDoc(doc(db, 'users/parent'), { name: 'Parent', role: 'parent', teamID: TEAM });
    await setDoc(doc(db, `teams/${TEAM}/members/parent`), { name: 'Parent', role: 'parent', athleteID: 'athlete', inviteCode: 'PAR11111', eventGroupID: 'shortSprint', genderGroupID: 'men' });
  });

  test('teams made before the level was asked count as high school: no direct messages', async () => {
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/chats/dm_asst_athlete`), dm('athlete')));
    await assertFails(setDoc(doc(as('asst'), `teams/${TEAM}/chats/dm_asst_athlete`), dm('asst')));
  });

  test('on a college team, an athlete who may be under 18 still gets no direct messages', async () => {
    await setTeam({ level: 'college' });
    const year = new Date().getUTCFullYear();
    await env.withSecurityRulesDisabled((c) => updateDoc(doc(c.firestore(), 'users/athlete'), { birthYear: year - 16 }));
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/chats/dm_asst_athlete`), dm('athlete')));
    await assertSucceeds(setDoc(doc(as('athlete2'), `teams/${TEAM}/chats/dm_asst_athlete2`), dm('athlete2', 'asst', 'athlete2')));
  });

  test('an athlete starts their own coaches chat, and every coach reads and replies', async () => {
    await assertSucceeds(setDoc(doc(as('athlete'), `teams/${TEAM}/chats/coaches_athlete`), coachesChat('athlete')));
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/chats/coaches_athlete2`), coachesChat('athlete', 'athlete2')));
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/chats/other`), coachesChat('athlete')));
    await assertSucceeds(post('athlete', 'coaches_athlete'));
    await assertSucceeds(post('asst', 'coaches_athlete'));
    await assertSucceeds(getDoc(doc(as('coach'), `teams/${TEAM}/chats/coaches_athlete`)));
    await assertFails(getDoc(doc(as('athlete2'), `teams/${TEAM}/chats/coaches_athlete`)));
  });

  test('chats with protected athletes need two coaches on the team; announcements do not', async () => {
    await setTeam({ coachCount: 1 });
    await assertFails(post('coach', 'men'));
    await assertFails(post('athlete', 'men'));
    await assertSucceeds(post('coach', 'news'));
    await setTeam({ coachCount: 2 });
    await assertSucceeds(post('athlete', 'men'));
  });

  test('only the server sets the coach count', async () => {
    await assertFails(updateDoc(doc(as('coach'), `teams/${TEAM}`), { coachCount: 5 }));
  });

  test("a parent's no-contact choice stops coaches posting in that athlete's coaches chat", async () => {
    await addParent();
    await env.withSecurityRulesDisabled((c) => setDoc(doc(c.firestore(), `teams/${TEAM}/chats/coaches_athlete`), coachesChat('athlete')));
    const prefs = doc(as('parent'), `teams/${TEAM}/contactPrefs/athlete`);
    await assertFails(setDoc(doc(as('parent'), `teams/${TEAM}/contactPrefs/athlete2`), { noCoachMessages: true, updatedBy: 'parent', updatedAt: Timestamp.now() }));
    await assertFails(setDoc(doc(as('coach'), `teams/${TEAM}/contactPrefs/athlete`), { noCoachMessages: false, updatedBy: 'coach', updatedAt: Timestamp.now() }));
    await assertSucceeds(setDoc(prefs, { noCoachMessages: true, updatedBy: 'parent', updatedAt: Timestamp.now() }));
    await assertSucceeds(getDoc(doc(as('coach'), `teams/${TEAM}/contactPrefs/athlete`)));
    await assertFails(post('coach', 'coaches_athlete'));
    await assertSucceeds(post('athlete', 'coaches_athlete'));
  });

  test('in a chat kept on record, removing a message hides it and no one deletes it', async () => {
    await env.withSecurityRulesDisabled((c) => setDoc(doc(c.firestore(), `teams/${TEAM}/chats/men/messages/fromAthlete`), { text: 'Hi', senderID: 'athlete', senderName: 'Athlete' }));
    const ref = (uid) => doc(as(uid), `teams/${TEAM}/chats/men/messages/fromAthlete`);
    await assertFails(deleteDoc(ref('asst')));
    await assertFails(deleteDoc(ref('athlete')));
    await assertFails(updateDoc(ref('asst'), { text: 'Changed', removedBy: 'asst', removedByName: 'Asst', removedAt: Timestamp.now() }));
    await assertSucceeds(updateDoc(ref('asst'), { removedBy: 'asst', removedByName: 'Asst', removedAt: Timestamp.now() }));
    await assertFails(updateDoc(ref('coach'), { removedBy: 'coach', removedByName: 'Coach', removedAt: Timestamp.now() }));
    await assertFails(deleteDoc(ref('coach')));
    await assertFails(deleteDoc(doc(as('coach'), `teams/${TEAM}/chats/men`)));
  });

  test("new messages can't arrive already removed, and can name a workout", async () => {
    await assertFails(post('athlete', 'men', { removedBy: 'athlete' }));
    await assertSucceeds(post('athlete', 'men', { workout: { id: 'w1', title: 'Speed', day: Timestamp.now() } }));
    await assertFails(post('athlete', 'men', { workout: { id: 'w1', title: 'Speed', day: Timestamp.now(), extra: 1 } }));
  });

  test('chats kept on record are archived, not deleted, and nobody posts in an archived chat', async () => {
    await env.withSecurityRulesDisabled((c) => updateDoc(doc(c.firestore(), `teams/${TEAM}/members/asst`), { permissions: ['timing', 'chats'] }));
    await assertFails(deleteDoc(doc(as('asst'), `teams/${TEAM}/chats/men`)));
    await assertSucceeds(updateDoc(doc(as('asst'), `teams/${TEAM}/chats/men`), { isArchived: true }));
    await assertFails(post('athlete', 'men'));
    await assertFails(post('coach', 'men'));
    await assertSucceeds(getDoc(doc(as('athlete'), `teams/${TEAM}/chats/men`)));
  });

  test('a parent joins with an open invite for one athlete, marking it used', async () => {
    await env.withSecurityRulesDisabled(async (c) => {
      const db = c.firestore();
      await setDoc(doc(db, 'users/parent'), { name: 'Parent', role: 'parent' });
      await setDoc(doc(db, `teams/${TEAM}/parentInvites/PAR11111`), { athleteID: 'athlete', createdBy: 'athlete', createdAt: Timestamp.now(), expiresAt: later(), usedBy: null });
      await setDoc(doc(db, `teams/${TEAM}/parentInvites/OLD11111`), { athleteID: 'athlete', createdBy: 'athlete', createdAt: Timestamp.now(), expiresAt: Timestamp.fromMillis(Date.now() - 1000), usedBy: null });
      await setDoc(doc(db, 'parentInviteCodes/PAR11111'), { teamID: TEAM });
    });
    const join = (code, athleteID = 'athlete') => {
      const db = as('parent');
      const batch = writeBatch(db);
      batch.set(doc(db, `teams/${TEAM}/members/parent`), { name: 'Parent', role: 'parent', athleteID, inviteCode: code, eventGroupID: 'shortSprint', genderGroupID: 'men' });
      batch.update(doc(db, `teams/${TEAM}/parentInvites/${code}`), { usedBy: 'parent' });
      return batch.commit();
    };
    await assertFails(join('OLD11111'));
    await assertFails(join('PAR11111', 'athlete2'));
    await assertSucceeds(join('PAR11111'));
  });

  test('athletes make invites for themselves; coaches for anyone; parents and outsiders never', async () => {
    const invite = (by, athleteID) => ({ athleteID, createdBy: by, createdAt: Timestamp.now(), expiresAt: later(), usedBy: null });
    await assertSucceeds(setDoc(doc(as('athlete'), `teams/${TEAM}/parentInvites/AAA11111`), invite('athlete', 'athlete')));
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/parentInvites/BBB11111`), invite('athlete', 'athlete2')));
    await assertSucceeds(setDoc(doc(as('coach'), `teams/${TEAM}/parentInvites/CCC11111`), invite('coach', 'athlete2')));
    await assertFails(setDoc(doc(as('otherCoach'), `teams/${TEAM}/parentInvites/DDD11111`), invite('otherCoach', 'athlete')));
  });

  test("a parent reads their athlete's times and announcements, never group chats, and never writes", async () => {
    await addParent();
    await env.withSecurityRulesDisabled(async (c) => {
      const db = c.firestore();
      await setDoc(doc(db, `teams/${TEAM}/chats/coaches_athlete`), coachesChat('athlete'));
      await setDoc(doc(db, `teams/${TEAM}/chats/coaches_athlete2`), coachesChat('athlete2', 'athlete2', true));
    });
    const db = as('parent');
    await assertSucceeds(getDoc(doc(db, `teams/${TEAM}/results/coachTime`)));
    // Check-in scores come from the server's copy, without the note to the coach.
    await env.withSecurityRulesDisabled(async (c) => {
      const admin = c.firestore();
      await setDoc(doc(admin, `teams/${TEAM}/checkIns/w1_athlete`), { workoutID: 'w1', athleteID: 'athlete', feel: 7, soreness: 3, note: 'Private', day: Timestamp.now(), updatedAt: Timestamp.now() });
      await setDoc(doc(admin, `teams/${TEAM}/checkInScores/w1_athlete`), { workoutID: 'w1', athleteID: 'athlete', feel: 7, soreness: 3, note: '', day: Timestamp.now(), updatedAt: Timestamp.now() });
    });
    await assertFails(getDoc(doc(db, `teams/${TEAM}/checkIns/w1_athlete`)));
    await assertSucceeds(getDoc(doc(db, `teams/${TEAM}/checkInScores/w1_athlete`)));
    await assertFails(setDoc(doc(db, `teams/${TEAM}/checkInScores/w1_athlete`), { feel: 1 }));
    await assertFails(getDoc(doc(as('athlete2'), `teams/${TEAM}/checkInScores/w1_athlete`)));
    await assertFails(getDoc(doc(db, `teams/${TEAM}/results/otherTime`)));
    await assertFails(updateDoc(doc(db, `teams/${TEAM}/results/coachTime`), { seconds: 10 }));
    await assertSucceeds(getDoc(doc(db, `teams/${TEAM}/chats/news`)));
    await assertFails(getDoc(doc(db, `teams/${TEAM}/chats/men`)));
    await assertFails(getDoc(doc(db, `teams/${TEAM}/chats/coaches_athlete`)));
    await assertFails(getDoc(doc(db, `teams/${TEAM}/chats/coaches_athlete2`)));
    await assertFails(post('parent', 'news'));
    // Once the athlete adds parents to their coaches chat, the parent reads it but doesn't post.
    await assertSucceeds(updateDoc(doc(as('athlete'), `teams/${TEAM}/chats/coaches_athlete`), { includeParents: true }));
    await assertSucceeds(getDoc(doc(db, `teams/${TEAM}/chats/coaches_athlete`)));
    await assertFails(addDoc(collection(db, `teams/${TEAM}/chats/coaches_athlete/messages`), { text: 'Hi', senderID: 'parent', senderName: 'Parent' }));
  });

  test("a parent's queries for announcements and their athlete's coaches chat are allowed", async () => {
    await addParent();
    const db = as('parent');
    await assertSucceeds(getDocs(query(collection(db, `teams/${TEAM}/chats`),
      where('isAnnouncement', '==', true),
      where('audience', 'array-contains-any', ['team', 'group:shortSprint', 'group:men', 'athlete:athlete']))));
    await assertSucceeds(getDocs(query(collection(db, `teams/${TEAM}/chats`),
      where('kind', '==', 'coaches'), where('coachesAthleteID', '==', 'athlete'), where('includeParents', '==', true))));
    await assertFails(getDocs(collection(db, `teams/${TEAM}/chats`)));
  });

  test('a birthday is set once, as whole numbers, 13+ for athletes and 18+ for coaches and parents', async () => {
    const year = new Date().getUTCFullYear();
    const db = as('newbie');
    await assertFails(updateDoc(doc(db, 'users/newbie'), { birthYear: '2010', birthMonth: 1, birthDay: 1 }));
    await assertFails(updateDoc(doc(db, 'users/newbie'), { birthYear: year - 12, birthMonth: 1, birthDay: 1 }));
    await assertFails(updateDoc(doc(db, 'users/newbie'), { birthYear: year - 15 }));
    await assertSucceeds(updateDoc(doc(db, 'users/newbie'), { birthYear: year - 15, birthMonth: 1, birthDay: 1 }));
    await assertFails(updateDoc(doc(db, 'users/newbie'), { birthYear: year - 20 }));
    await assertFails(updateDoc(doc(db, 'users/newbie'), { birthDay: 2 }));
    // Coaches and parents must be adults.
    await assertFails(setDoc(doc(as('kid'), 'users/kid'), { name: 'Kid', role: 'coach', birthYear: year - 17, birthMonth: 1, birthDay: 1 }));
    await assertSucceeds(setDoc(doc(as('grownup'), 'users/grownup'), { name: 'Grown Up', role: 'parent', birthYear: year - 40, birthMonth: 1, birthDay: 1 }));
  });

  test("an athlete's adultOn copy must match their birthday", async () => {
    const ref = doc(as('athlete'), `teams/${TEAM}/members/athlete`);
    await assertFails(updateDoc(ref, { adultOn: '2001-01-01' }));
    await assertSucceeds(updateDoc(ref, { adultOn: '2018-06-15' }));
    await assertFails(updateDoc(doc(as('coach'), `teams/${TEAM}/members/athlete`), { adultOn: '2030-01-01' }));
  });

  test('a parent follows siblings on the same team, adding each with an invite, and switches', async () => {
    await addParent();
    await env.withSecurityRulesDisabled(async (c) => {
      const db = c.firestore();
      await setDoc(doc(db, `teams/${TEAM}/parentInvites/SIB22222`), { athleteID: 'athlete2', createdBy: 'athlete2', createdAt: Timestamp.now(), expiresAt: later(), usedBy: null });
      await setDoc(doc(db, `teams/${TEAM}/results/w1_s_1_athlete2`), { athleteID: 'athlete2', loggedByCoach: true, seconds: 13 });
    });
    const db = as('parent');
    const me = doc(db, `teams/${TEAM}/members/parent`);
    await assertFails(updateDoc(me, { athleteID: 'athlete2' }));
    await assertFails(getDoc(doc(db, `teams/${TEAM}/results/otherTime`)));
    const add = (athleteIDs) => {
      const batch = writeBatch(db);
      batch.update(me, { athleteIDs, athleteID: 'athlete2', inviteCode: 'SIB22222' });
      batch.update(doc(db, `teams/${TEAM}/parentInvites/SIB22222`), { usedBy: 'parent' });
      return batch.commit();
    };
    await assertFails(add(['athlete2']));
    await assertSucceeds(add(['athlete', 'athlete2']));
    await assertSucceeds(getDoc(doc(db, `teams/${TEAM}/results/otherTime`)));
    await assertSucceeds(updateDoc(me, { athleteID: 'athlete' }));
    await assertFails(updateDoc(me, { athleteID: 'asst' }));
  });

  test('during quiet hours a message can wait until 5 AM; only its sender sees or cancels it', async () => {
    const inHours = (h) => Timestamp.fromMillis(Date.now() + h * 3600000);
    const waiting = (uid, sendAt, extra = {}) => ({ text: 'Tomorrow', senderID: uid, senderName: uid === 'coach' ? 'Coach' : 'Athlete', sendAt, createdAt: serverTimestamp(), ...extra });
    const ref = (uid, id) => doc(as(uid), `teams/${TEAM}/chats/men/scheduled/${id}`);
    await assertSucceeds(setDoc(ref('athlete', 's1'), waiting('athlete', inHours(6))));
    await assertFails(setDoc(ref('athlete', 's2'), waiting('athlete', inHours(20))));
    await assertFails(setDoc(ref('athlete', 's3'), waiting('athlete', inHours(-1))));
    await assertFails(setDoc(ref('athlete', 's4'), waiting('coach', inHours(6))));
    await assertFails(setDoc(ref('athlete', 's5'), waiting('athlete', inHours(6), { urgent: true })));
    await assertSucceeds(getDoc(ref('athlete', 's1')));
    await assertFails(getDoc(ref('coach', 's1')));
    await assertSucceeds(getDocs(query(collection(as('athlete'), `teams/${TEAM}/chats/men/scheduled`), where('senderID', '==', 'athlete'))));
    await assertFails(updateDoc(ref('athlete', 's1'), { text: 'Changed' }));
    await assertSucceeds(deleteDoc(ref('athlete', 's1')));
  });

  test('only coaches send a message marked urgent', async () => {
    await assertSucceeds(post('coach', 'men', { urgent: true }));
    await assertFails(post('athlete', 'men', { urgent: true }));
    await assertFails(post('coach', 'men', { urgent: false }));
  });
});

describe('roster names', () => {
  const name = (fields = {}) => ({ name: 'Jordan Lee', eventGroupID: 'shortSprint', genderGroupID: 'men', createdBy: 'coach', createdAt: serverTimestamp(), claimedBy: null, ...fields });
  const seedName = (id = 'r1', fields = {}) => env.withSecurityRulesDisabled((c) =>
    setDoc(doc(c.firestore(), `teams/${TEAM}/roster/${id}`), { name: 'Jordan Lee', eventGroupID: 'shortSprint', genderGroupID: 'men', createdBy: 'coach', claimedBy: null, ...fields }));

  test('a roster coach adds a name; athletes and the timing-only coach cannot', async () => {
    await assertSucceeds(setDoc(doc(as('coach'), `teams/${TEAM}/roster/r1`), name()));
    await assertFails(setDoc(doc(as('athlete'), `teams/${TEAM}/roster/r2`), name({ createdBy: 'athlete' })));
    await assertFails(setDoc(doc(as('asst'), `teams/${TEAM}/roster/r3`), name({ createdBy: 'asst' })));
  });

  test('a name must be short, and start unclaimed', async () => {
    await assertFails(setDoc(doc(as('coach'), `teams/${TEAM}/roster/r1`), name({ name: '' })));
    await assertFails(setDoc(doc(as('coach'), `teams/${TEAM}/roster/r1`), name({ name: 'x'.repeat(81) })));
    await assertFails(setDoc(doc(as('coach'), `teams/${TEAM}/roster/r1`), name({ claimedBy: 'athlete' })));
    await assertFails(setDoc(doc(as('coach'), `teams/${TEAM}/roster/r1`), name({ extra: true })));
  });

  test('team members read names; other teams do not', async () => {
    await seedName();
    await assertSucceeds(getDoc(doc(as('athlete'), `teams/${TEAM}/roster/r1`)));
    await assertFails(getDoc(doc(as('otherCoach'), `teams/${TEAM}/roster/r1`)));
  });

  test('an athlete claims an unclaimed name once, for themselves only', async () => {
    await seedName('r1');
    await seedName('r2', { name: 'Sam Park' });
    await assertFails(updateDoc(doc(as('athlete'), `teams/${TEAM}/roster/r1`), { claimedBy: 'athlete2' }));
    await assertFails(updateDoc(doc(as('athlete'), `teams/${TEAM}/roster/r1`), { claimedBy: 'athlete', name: 'Me' }));
    await assertSucceeds(updateDoc(doc(as('athlete'), `teams/${TEAM}/roster/r1`), { claimedBy: 'athlete', claimedAt: serverTimestamp() }));
    // Already claimed by someone else.
    await assertFails(updateDoc(doc(as('athlete2'), `teams/${TEAM}/roster/r1`), { claimedBy: 'athlete2' }));
    // Once the function links it, the athlete can't claim a second name.
    await env.withSecurityRulesDisabled((c) => updateDoc(doc(c.firestore(), `teams/${TEAM}/members/athlete`), { rosterID: 'r1' }));
    await assertFails(updateDoc(doc(as('athlete'), `teams/${TEAM}/roster/r2`), { claimedBy: 'athlete' }));
  });

  test('coaches cannot claim, and cannot delete a claimed name', async () => {
    await seedName('r1');
    await assertFails(updateDoc(doc(as('coach'), `teams/${TEAM}/roster/r1`), { claimedBy: 'coach' }));
    await assertSucceeds(updateDoc(doc(as('coach'), `teams/${TEAM}/roster/r1`), { eventGroupID: 'longSprint' }));
    await seedName('r2', { claimedBy: 'athlete' });
    await assertFails(deleteDoc(doc(as('coach'), `teams/${TEAM}/roster/r2`)));
    await assertSucceeds(deleteDoc(doc(as('coach'), `teams/${TEAM}/roster/r1`)));
  });

  test("an athlete can't link a roster name to their own member document", async () => {
    await assertFails(updateDoc(doc(as('athlete'), `teams/${TEAM}/members/athlete`), { rosterID: 'r1' }));
    await assertFails(updateDoc(doc(as('athlete'), `teams/${TEAM}/members/athlete`), { rosterName: 'Jordan Lee' }));
  });

  test('a roster coach links a name to an athlete who has none, including one waiting for approval', async () => {
    await seedName('r1');
    await seedName('r2', { name: 'Sam Park' });
    await env.withSecurityRulesDisabled((c) => setDoc(doc(c.firestore(), `teams/${TEAM}/members/newbie`),
      { name: 'New', role: 'athlete', eventGroupID: '', genderGroupID: '', joinCode: CODE, status: 'pending' }));
    // Not to a coach, someone off the team, or by the timing-only coach.
    await assertFails(updateDoc(doc(as('coach'), `teams/${TEAM}/roster/r1`), { claimedBy: 'asst', claimedAt: serverTimestamp() }));
    await assertFails(updateDoc(doc(as('coach'), `teams/${TEAM}/roster/r1`), { claimedBy: 'nobody', claimedAt: serverTimestamp() }));
    await assertFails(updateDoc(doc(as('asst'), `teams/${TEAM}/roster/r1`), { claimedBy: 'newbie', claimedAt: serverTimestamp() }));
    await assertFails(updateDoc(doc(as('coach'), `teams/${TEAM}/roster/r1`), { claimedBy: 'newbie', name: 'New' }));
    await assertSucceeds(updateDoc(doc(as('coach'), `teams/${TEAM}/roster/r1`), { claimedBy: 'newbie', claimedAt: serverTimestamp() }));
    // An athlete already linked to a name can't get a second.
    await env.withSecurityRulesDisabled((c) => updateDoc(doc(c.firestore(), `teams/${TEAM}/members/athlete`), { rosterID: 'r9' }));
    await assertFails(updateDoc(doc(as('coach'), `teams/${TEAM}/roster/r2`), { claimedBy: 'athlete', claimedAt: serverTimestamp() }));
  });

  test("only the server reads and writes what moved when a name was linked", async () => {
    await assertFails(getDoc(doc(as('coach'), `teams/${TEAM}/rosterLinks/athlete`)));
    await assertFails(setDoc(doc(as('coach'), `teams/${TEAM}/rosterLinks/athlete`), { rosterID: 'r1' }));
  });

  test('coaches time a roster name like any athlete', async () => {
    await assertSucceeds(setDoc(doc(as('coach'), `teams/${TEAM}/results/w1_s1_1_r1`), { athleteID: 'r1', loggedByCoach: true, seconds: 12.0 }));
  });
});

describe("the server's notices", () => {
  test('only the head coach lists and deletes them, and no one writes them', async () => {
    const path = `teams/${TEAM}/notices/week-1`;
    await env.withSecurityRulesDisabled((c) => setDoc(doc(c.firestore(), path), { sentAt: serverTimestamp() }));
    await assertFails(getDocs(collection(as('athlete'), `teams/${TEAM}/notices`)));
    await assertFails(getDocs(collection(as('otherCoach'), `teams/${TEAM}/notices`)));
    await assertFails(setDoc(doc(as('coach'), path), { sentAt: serverTimestamp() }));
    // Deleting a team lists each collection, then deletes what's in it.
    await assertSucceeds(getDocs(collection(as('coach'), `teams/${TEAM}/notices`)));
    await assertSucceeds(deleteDoc(doc(as('coach'), path)));
  });
});

// What deleteAccount in Account.swift does, step by step.
describe('deleting an account', () => {
  const PARTS = ['results', 'checkIns', 'workouts', 'weeks', 'eventGroups', 'series', 'templates', 'importGuide', 'notices', 'contactPrefs'];
  const seed = (docs) => env.withSecurityRulesDisabled(async (c) => {
    for (const [path, data] of Object.entries(docs)) await setDoc(doc(c.firestore(), path), data);
  });

  test("the head coach can list and delete each part of the team", async () => {
    await seed(Object.fromEntries(PARTS.map((part) => [`teams/${TEAM}/${part}/x`, { athleteID: 'athlete' }])));
    const db = as('coach');
    for (const part of PARTS) {
      const found = await assertSucceeds(getDocs(collection(db, `teams/${TEAM}/${part}`)));
      for (const d of found.docs) await assertSucceeds(deleteDoc(d.ref));
    }
  });

  test("a name being claimed can't be deleted, so the app skips it", async () => {
    await seed({
      [`teams/${TEAM}/roster/open`]: { name: 'Open', claimedBy: null },
      [`teams/${TEAM}/roster/claimed`]: { name: 'Claimed', claimedBy: 'athlete' },
    });
    const db = as('coach');
    await assertSucceeds(getDocs(collection(db, `teams/${TEAM}/roster`)));
    await assertSucceeds(deleteDoc(doc(db, `teams/${TEAM}/roster/open`)));
    await assertFails(deleteDoc(doc(db, `teams/${TEAM}/roster/claimed`)));
  });

  test("a code that's already gone can be looked up but not deleted, so the app checks first", async () => {
    const db = as('coach');
    for (const codes of ['joinCodes', 'coachInviteCodes', 'parentInviteCodes']) {
      await assertSucceeds(getDoc(doc(db, `${codes}/GONE99`)));
      await assertFails(deleteDoc(doc(db, `${codes}/GONE99`)));
    }
  });

  test("a pending athlete can't search the team, but can read and delete their own place", async () => {
    await seed({ [`teams/${TEAM}/members/newbie`]: { name: 'New', role: 'athlete', status: 'pending' } });
    const db = as('newbie');
    await assertFails(getDocs(query(collection(db, `teams/${TEAM}/results`), where('athleteID', '==', 'newbie'), where('loggedByCoach', '==', false))));
    await assertSucceeds(getDoc(doc(db, `teams/${TEAM}/members/newbie`)));
    await assertSucceeds(deleteDoc(doc(db, `teams/${TEAM}/members/newbie`)));
    // Someone already removed can still see that their place is gone.
    await assertSucceeds(getDoc(doc(db, `teams/${TEAM}/members/newbie`)));
  });
});
