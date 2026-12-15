// firestore.rules in the Firestore emulator: since SCRUM-96 the backend
// writes every score with admin credentials, and clients cannot.
// Run from this folder: npm install, then npm test (needs Java for the emulator).
import { readFileSync } from 'node:fs';
import { after, before, beforeEach, describe, test } from 'node:test';

import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  addDoc,
  collection,
  doc,
  getDoc,
  increment,
  setDoc,
  updateDoc,
} from 'firebase/firestore';

let env;

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-rummikub',
    firestore: { rules: readFileSync(new URL('../firestore.rules', import.meta.url), 'utf8') },
  });
});

after(async () => {
  await env?.cleanup();
});

beforeEach(async () => {
  await env.clearFirestore();
  // What the backend wrote, bypassing the rules.
  await env.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, 'users/alice'), { display_name: 'Alice', total_tiles_dropped: 5 });
    await setDoc(doc(db, 'global_arena/sol_x'), { algorithm_score: 3, source: 'solver' });
    await setDoc(doc(db, 'arena_attempts/a1'), { user_id: 'alice', challenge_id: 'sol_x', tiles_dropped: 2 });
    await setDoc(doc(db, 'games_history/g1'), { user_id: 'alice', source: 'arena', tiles_dropped: 2 });
    await setDoc(doc(db, 'users/alice/positions/sol_x'), { solver_best: 3 });
  });
});

const alice = () => env.authenticatedContext('alice').firestore();
const stranger = () => env.unauthenticatedContext().firestore();

describe('users', () => {
  test('a client cannot change its own total_tiles_dropped', async () => {
    await assertFails(updateDoc(doc(alice(), 'users/alice'), { total_tiles_dropped: 500 }));
    await assertFails(updateDoc(doc(alice(), 'users/alice'), { total_tiles_dropped: increment(1) }));
    await assertFails(
      setDoc(doc(alice(), 'users/alice'), { total_tiles_dropped: 6 }, { merge: true }),
    );
  });

  test('a client cannot set its own leaderboard fields', async () => {
    for (const field of ['tiles_beating_algorithm', 'challenges_beaten', 'challenges_matched']) {
      await assertFails(updateDoc(doc(alice(), 'users/alice'), { [field]: 50 }));
      await assertFails(setDoc(doc(alice(), 'users/alice'), { [field]: 1 }, { merge: true }));
      const dan = env.authenticatedContext('dan').firestore();
      await assertFails(setDoc(doc(dan, 'users/dan'), { display_name: 'Dan', [field]: 0 }));
    }
  });

  test('a client can still rename itself', async () => {
    await assertSucceeds(
      setDoc(doc(alice(), 'users/alice'), { display_name: 'Ali' }, { merge: true }),
    );
  });

  test('a new player starts at zero', async () => {
    const bob = env.authenticatedContext('bob').firestore();
    await assertSucceeds(setDoc(doc(bob, 'users/bob'), { display_name: 'Bob', total_tiles_dropped: 0 }));
    await assertFails(setDoc(doc(bob, 'users/bob2'), { display_name: 'Bob', total_tiles_dropped: 0 }));
    const carol = env.authenticatedContext('carol').firestore();
    await assertFails(setDoc(doc(carol, 'users/carol'), { display_name: 'C', total_tiles_dropped: 9 }));
  });

  test('the leaderboard stays readable to signed-in players', async () => {
    await assertSucceeds(getDoc(doc(alice(), 'users/alice')));
    await assertFails(getDoc(doc(stranger(), 'users/alice')));
  });

  test('positions are read-only for their player', async () => {
    await assertSucceeds(getDoc(doc(alice(), 'users/alice/positions/sol_x')));
    await assertFails(setDoc(doc(alice(), 'users/alice/positions/sol_y'), { solver_best: 1 }));
    await assertFails(updateDoc(doc(alice(), 'users/alice/positions/sol_x'), { solver_best: 4 }));
  });
});

describe('arena_attempts', () => {
  test('a client cannot write an attempt', async () => {
    await assertFails(
      addDoc(collection(alice(), 'arena_attempts'), {
        user_id: 'alice',
        challenge_id: 'sol_x',
        tiles_dropped: 14,
      }),
    );
    await assertFails(updateDoc(doc(alice(), 'arena_attempts/a1'), { tiles_dropped: 14 }));
  });

  test('attempts stay readable', async () => {
    await assertSucceeds(getDoc(doc(alice(), 'arena_attempts/a1')));
  });
});

describe('games_history', () => {
  test('a client cannot write history, arena or solver', async () => {
    for (const source of ['arena', 'solver']) {
      await assertFails(
        addDoc(collection(alice(), 'games_history'), { user_id: 'alice', source, tiles_dropped: 3 }),
      );
    }
  });

  test('a player reads only their own games', async () => {
    await assertSucceeds(getDoc(doc(alice(), 'games_history/g1')));
    const bob = env.authenticatedContext('bob').firestore();
    await assertFails(getDoc(doc(bob, 'games_history/g1')));
  });
});

describe('global_arena', () => {
  test('a client cannot publish or change a challenge', async () => {
    await assertFails(setDoc(doc(alice(), 'global_arena/sol_y'), { algorithm_score: 1 }));
    await assertFails(updateDoc(doc(alice(), 'global_arena/sol_x'), { algorithm_score: 0 }));
  });

  test('challenges stay readable', async () => {
    await assertSucceeds(getDoc(doc(alice(), 'global_arena/sol_x')));
  });
});

describe('vision_corrections', () => {
  test('anonymous training data can still be added', async () => {
    await assertSucceeds(addDoc(collection(alice(), 'vision_corrections'), { edits: {} }));
    await assertFails(addDoc(collection(alice(), 'vision_corrections'), { user_id: 'alice' }));
  });
});
