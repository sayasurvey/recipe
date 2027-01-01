import { readFileSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { before, after, beforeEach, test } from 'node:test';
import {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} from '@firebase/rules-unit-testing';
import { ref, uploadBytes, getBytes, deleteObject } from 'firebase/storage';

const __dirname = dirname(fileURLToPath(import.meta.url));
const rules = readFileSync(resolve(__dirname, '../../storage.rules'), 'utf8');

let testEnv;

before(async () => {
  testEnv = await initializeTestEnvironment({
    projectId: 'recipe-pocket-rules-test',
    storage: { rules },
  });
});

after(async () => {
  await testEnv?.cleanup();
});

beforeEach(async () => {
  await testEnv.clearStorage();
});

test('本人は5MB未満の画像ファイルをアップロード・上書き・取得・削除できる', async () => {
  const storage = testEnv.authenticatedContext('alice').storage();
  const fileRef = ref(storage, 'users/alice/recipes/r1.jpg');

  await assertSucceeds(
    uploadBytes(fileRef, new Uint8Array([1, 2, 3]), { contentType: 'image/jpeg' }),
  );
  // 上書き（update）
  await assertSucceeds(
    uploadBytes(fileRef, new Uint8Array([4, 5, 6]), { contentType: 'image/jpeg' }),
  );
  await assertSucceeds(getBytes(fileRef));
  await assertSucceeds(deleteObject(fileRef));
});

test('未認証ユーザーおよび別ユーザーはアクセスできない', async () => {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const fileRef = ref(ctx.storage(), 'users/alice/recipes/r1.jpg');
    await uploadBytes(fileRef, new Uint8Array([1, 2, 3]), { contentType: 'image/jpeg' });
  });

  const unauthRef = ref(testEnv.unauthenticatedContext().storage(), 'users/alice/recipes/r1.jpg');
  const bobRef = ref(testEnv.authenticatedContext('bob').storage(), 'users/alice/recipes/r1.jpg');

  await assertFails(getBytes(unauthRef));
  await assertFails(getBytes(bobRef));
  await assertFails(uploadBytes(bobRef, new Uint8Array([1, 2, 3]), { contentType: 'image/jpeg' }));
  await assertFails(deleteObject(bobRef));
});

test('画像以外の contentType・SVG および 5MB 以上のファイルは拒否され、5MB未満の境界は許可される', async () => {
  const storage = testEnv.authenticatedContext('alice').storage();

  await assertFails(
    uploadBytes(
      ref(storage, 'users/alice/recipes/evil.txt'),
      new Uint8Array([1, 2, 3]),
      { contentType: 'text/plain' },
    ),
  );
  await assertFails(
    uploadBytes(
      ref(storage, 'users/alice/recipes/evil.svg'),
      new Uint8Array([1, 2, 3]),
      { contentType: 'image/svg+xml' },
    ),
  );
  await assertFails(
    uploadBytes(
      ref(storage, 'users/alice/recipes/huge.jpg'),
      new Uint8Array(5 * 1024 * 1024),
      { contentType: 'image/jpeg' },
    ),
  );
  await assertSucceeds(
    uploadBytes(
      ref(storage, 'users/alice/recipes/border.jpg'),
      new Uint8Array(5 * 1024 * 1024 - 1),
      { contentType: 'image/jpeg' },
    ),
  );
  await assertSucceeds(
    uploadBytes(
      ref(storage, 'users/alice/recipes/ok.png'),
      new Uint8Array([1, 2, 3]),
      { contentType: 'image/png' },
    ),
  );
  await assertSucceeds(
    uploadBytes(
      ref(storage, 'users/alice/recipes/ok.webp'),
      new Uint8Array([1, 2, 3]),
      { contentType: 'image/webp' },
    ),
  );
});

test('users/{uid}/recipes/ 以外のパスへのアクセスは拒否される', async () => {
  const storage = testEnv.authenticatedContext('alice').storage();
  const rootRef = ref(storage, 'recipes/r1.jpg');
  const otherPrefixRef = ref(storage, 'public/r1.jpg');
  const otherUserSubdirRef = ref(storage, 'users/alice/other/x.jpg');
  const nestedRecipeRef = ref(storage, 'users/alice/recipes/sub/r1.jpg');

  await assertFails(
    uploadBytes(rootRef, new Uint8Array([1, 2, 3]), { contentType: 'image/jpeg' }),
  );
  await assertFails(
    uploadBytes(otherPrefixRef, new Uint8Array([1, 2, 3]), { contentType: 'image/jpeg' }),
  );
  await assertFails(
    uploadBytes(otherUserSubdirRef, new Uint8Array([1, 2, 3]), { contentType: 'image/jpeg' }),
  );
  await assertFails(
    uploadBytes(nestedRecipeRef, new Uint8Array([1, 2, 3]), { contentType: 'image/jpeg' }),
  );
});
