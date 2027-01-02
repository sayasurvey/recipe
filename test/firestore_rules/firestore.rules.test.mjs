import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { after, before, beforeEach, describe, it } from 'node:test';
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  deleteDoc,
  deleteField,
  doc,
  getDoc,
  serverTimestamp,
  setDoc,
  Timestamp,
  updateDoc,
} from 'firebase/firestore';

const RULES_PATH = path.resolve(import.meta.dirname, '../../firestore.rules');
const PROJECT_ID = 'recipe-pocket-rules-test';

let testEnv;

function validRecipeData(overrides = {}) {
  return {
    id: 'r1',
    title: '親子丼',
    sourceType: 'manual',
    sourceUrl: null,
    sourceBookTitle: null,
    sourceBookPage: null,
    servings: 2,
    cookingTimeMinutes: 20,
    ingredients: [{ id: 'ing_1', name: '鶏もも肉', amount: '200g' }],
    steps: [{ order: 1, instruction: '鶏肉を切る', note: '一口大' }],
    notes: 'メモ',
    rating: 4,
    tasteMemo: 'おいしい',
    cookedCount: 0,
    lastCookedAt: null,
    isFavorite: false,
    folderIds: ['f1'],
    imageSource: 'none',
    imageUrl: null,
    imageStoragePath: null,
    imagePrompt: null,
    createdAt: serverTimestamp(),
    updatedAt: serverTimestamp(),
    ...overrides,
  };
}

function validFolderData(overrides = {}) {
  return {
    id: 'f1',
    name: '和食',
    iconName: 'folder',
    colorHex: '#D8603C',
    sortOrder: 0,
    createdAt: serverTimestamp(),
    updatedAt: serverTimestamp(),
    ...overrides,
  };
}

describe('Firestore Security Rules', () => {
  before(async () => {
    testEnv = await initializeTestEnvironment({
      projectId: PROJECT_ID,
      firestore: {
        rules: fs.readFileSync(RULES_PATH, 'utf8'),
      },
    });
  });

  beforeEach(async () => {
    await testEnv.clearFirestore();
  });

  after(async () => {
    await testEnv?.cleanup();
  });

  describe('認証・オーナー認可', () => {
    it('未認証ユーザーは読み書きできない', async () => {
      const db = testEnv.unauthenticatedContext().firestore();
      const recipeRef = doc(db, 'users/alice/recipes/r1');
      await assertFails(getDoc(recipeRef));
      await assertFails(setDoc(recipeRef, validRecipeData()));
      await assertFails(deleteDoc(recipeRef));
    });

    it('別ユーザーのデータは読み書き・削除できない', async () => {
      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        await setDoc(
          doc(ctx.firestore(), 'users/alice/recipes/r1'),
          validRecipeData({
            createdAt: Timestamp.fromDate(new Date('2026-12-01T00:00:00Z')),
            updatedAt: Timestamp.fromDate(new Date('2026-12-01T00:00:00Z')),
          }),
        );
      });

      const bobDb = testEnv.authenticatedContext('bob').firestore();
      const aliceRecipeRef = doc(bobDb, 'users/alice/recipes/r1');
      await assertFails(getDoc(aliceRecipeRef));
      await assertFails(
        updateDoc(aliceRecipeRef, {
          title: '改ざん',
          updatedAt: serverTimestamp(),
        }),
      );
      await assertFails(deleteDoc(aliceRecipeRef));
    });

    it('定義外コレクション・パスへの読み書きは拒否される', async () => {
      const db = testEnv.authenticatedContext('alice').firestore();
      const unknownRef = doc(db, 'other/doc1');
      await assertFails(getDoc(unknownRef));
      await assertFails(setDoc(unknownRef, { foo: 'bar' }));
    });
  });

  describe('recipes create', () => {
    it('正常なレシピを作成できる', async () => {
      const db = testEnv.authenticatedContext('alice').firestore();
      await assertSucceeds(
        setDoc(doc(db, 'users/alice/recipes/r1'), validRecipeData()),
      );
    });

    it('id と recipeId が不一致の場合は拒否される', async () => {
      const db = testEnv.authenticatedContext('alice').firestore();
      await assertFails(
        setDoc(
          doc(db, 'users/alice/recipes/r1'),
          validRecipeData({ id: 'different' }),
        ),
      );
    });

    it('createdAt / updatedAt が serverTimestamp でない場合は拒否される', async () => {
      const db = testEnv.authenticatedContext('alice').firestore();
      const past = Timestamp.fromDate(new Date('2026-01-01T00:00:00Z'));
      await assertFails(
        setDoc(
          doc(db, 'users/alice/recipes/r1'),
          validRecipeData({ createdAt: past }),
        ),
      );
      await assertFails(
        setDoc(
          doc(db, 'users/alice/recipes/r1'),
          validRecipeData({ updatedAt: past }),
        ),
      );
    });

    it('必須フィールド欠落・想定外キーは拒否される', async () => {
      const db = testEnv.authenticatedContext('alice').firestore();
      const noTitle = validRecipeData();
      delete noTitle.title;
      await assertFails(setDoc(doc(db, 'users/alice/recipes/r1'), noTitle));

      await assertFails(
        setDoc(
          doc(db, 'users/alice/recipes/r2'),
          validRecipeData({ id: 'r2', extraField: 'nope' }),
        ),
      );
    });

    it('文字数・数値・配列件数の境界値を正しく検証する', async () => {
      const db = testEnv.authenticatedContext('alice').firestore();

      // タイトル 200 文字 OK / 201 文字 NG
      await assertSucceeds(
        setDoc(
          doc(db, 'users/alice/recipes/t_ok'),
          validRecipeData({ id: 't_ok', title: 'a'.repeat(200) }),
        ),
      );
      await assertFails(
        setDoc(
          doc(db, 'users/alice/recipes/t_ng'),
          validRecipeData({ id: 't_ng', title: 'a'.repeat(201) }),
        ),
      );

      // sourceType / imageSource
      await assertFails(
        setDoc(
          doc(db, 'users/alice/recipes/st_ng'),
          validRecipeData({ id: 'st_ng', sourceType: 'invalid' }),
        ),
      );
      await assertFails(
        setDoc(
          doc(db, 'users/alice/recipes/is_ng'),
          validRecipeData({ id: 'is_ng', imageSource: 'invalid' }),
        ),
      );

      // sourceUrl（http/https OK、javascript:・改行入り・空白入りは NG）
      await assertSucceeds(
        setDoc(
          doc(db, 'users/alice/recipes/url_ok'),
          validRecipeData({
            id: 'url_ok',
            sourceType: 'web',
            sourceUrl: 'https://example.com/recipe?id=1#top',
          }),
        ),
      );
      for (const badUrl of [
        'javascript:alert(1)',
        'https://example.com/a b',
        'https://example.com/a\nb',
        'https://',
      ]) {
        await assertFails(
          setDoc(
            doc(db, 'users/alice/recipes/url_ng'),
            validRecipeData({
              id: 'url_ng',
              sourceType: 'web',
              sourceUrl: badUrl,
            }),
          ),
        );
      }

      // rating 0 / 5 OK、-0.1 / 5.1 NG
      await assertSucceeds(
        setDoc(
          doc(db, 'users/alice/recipes/rt_ok'),
          validRecipeData({ id: 'rt_ok', rating: 5 }),
        ),
      );
      await assertFails(
        setDoc(
          doc(db, 'users/alice/recipes/rt_ng1'),
          validRecipeData({ id: 'rt_ng1', rating: -0.1 }),
        ),
      );
      await assertFails(
        setDoc(
          doc(db, 'users/alice/recipes/rt_ng2'),
          validRecipeData({ id: 'rt_ng2', rating: 5.1 }),
        ),
      );

      // servings 1000 OK / 0, 1001 NG
      await assertSucceeds(
        setDoc(
          doc(db, 'users/alice/recipes/sv_ok'),
          validRecipeData({ id: 'sv_ok', servings: 1000 }),
        ),
      );
      await assertFails(
        setDoc(
          doc(db, 'users/alice/recipes/sv_ng1'),
          validRecipeData({ id: 'sv_ng1', servings: 0 }),
        ),
      );
      await assertFails(
        setDoc(
          doc(db, 'users/alice/recipes/sv_ng2'),
          validRecipeData({ id: 'sv_ng2', servings: 1001 }),
        ),
      );

      // cookingTimeMinutes 10080 OK / -1, 10081 NG
      await assertSucceeds(
        setDoc(
          doc(db, 'users/alice/recipes/ct_ok'),
          validRecipeData({ id: 'ct_ok', cookingTimeMinutes: 10080 }),
        ),
      );
      await assertFails(
        setDoc(
          doc(db, 'users/alice/recipes/ct_ng1'),
          validRecipeData({ id: 'ct_ng1', cookingTimeMinutes: -1 }),
        ),
      );
      await assertFails(
        setDoc(
          doc(db, 'users/alice/recipes/ct_ng2'),
          validRecipeData({ id: 'ct_ng2', cookingTimeMinutes: 10081 }),
        ),
      );

      // 配列上限（ingredients 200 OK / 201 NG、folderIds 50 OK / 51 NG）
      await assertSucceeds(
        setDoc(
          doc(db, 'users/alice/recipes/ing_ok'),
          validRecipeData({
            id: 'ing_ok',
            ingredients: Array.from({ length: 200 }, (_, i) => ({
              id: `ing_${i}`,
              name: `材料${i}`,
              amount: '1',
            })),
          }),
        ),
      );
      await assertFails(
        setDoc(
          doc(db, 'users/alice/recipes/ing_ng'),
          validRecipeData({
            id: 'ing_ng',
            ingredients: Array.from({ length: 201 }, (_, i) => ({
              id: `ing_${i}`,
              name: `材料${i}`,
              amount: '1',
            })),
          }),
        ),
      );
      await assertSucceeds(
        setDoc(
          doc(db, 'users/alice/recipes/fld_ok'),
          validRecipeData({
            id: 'fld_ok',
            folderIds: Array.from({ length: 50 }, (_, i) => `f_${i}`),
          }),
        ),
      );
      await assertFails(
        setDoc(
          doc(db, 'users/alice/recipes/fld_ng'),
          validRecipeData({
            id: 'fld_ng',
            folderIds: Array.from({ length: 51 }, (_, i) => `f_${i}`),
          }),
        ),
      );
      // folderIds 先頭要素の不正値（空文字・129文字・非string）
      for (const badFirstFolderId of ['', 'f'.repeat(129), 123, null]) {
        await assertFails(
          setDoc(
            doc(db, 'users/alice/recipes/fld_bad_item'),
            validRecipeData({
              id: 'fld_bad_item',
              folderIds: [badFirstFolderId],
            }),
          ),
        );
      }
    });
  });

  describe('recipes update / delete', () => {
    it('createdAt を維持し updatedAt に serverTimestamp を使えば更新・削除できる', async () => {
      const initialTime = Timestamp.fromDate(new Date('2026-12-01T00:00:00Z'));
      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        await setDoc(
          doc(ctx.firestore(), 'users/alice/recipes/r1'),
          validRecipeData({
            createdAt: initialTime,
            updatedAt: initialTime,
          }),
        );
      });

      const db = testEnv.authenticatedContext('alice').firestore();
      const ref = doc(db, 'users/alice/recipes/r1');
      await assertSucceeds(
        updateDoc(ref, { title: '更新後タイトル', updatedAt: serverTimestamp() }),
      );
      await assertSucceeds(deleteDoc(ref));
    });

    it('createdAt の変更や後付け、updatedAt 未指定は拒否される', async () => {
      const initialTime = Timestamp.fromDate(new Date('2026-12-01T00:00:00Z'));
      const otherTime = Timestamp.fromDate(new Date('2026-12-02T00:00:00Z'));
      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        const adminDb = ctx.firestore();
        await setDoc(
          doc(adminDb, 'users/alice/recipes/with_created'),
          validRecipeData({
            id: 'with_created',
            createdAt: initialTime,
            updatedAt: initialTime,
          }),
        );
        const noCreated = validRecipeData({
          id: 'no_created',
          updatedAt: initialTime,
        });
        delete noCreated.createdAt;
        await setDoc(
          doc(adminDb, 'users/alice/recipes/no_created'),
          noCreated,
        );
      });

      const db = testEnv.authenticatedContext('alice').firestore();
      await assertFails(
        updateDoc(doc(db, 'users/alice/recipes/with_created'), {
          title: '変更',
          createdAt: otherTime,
          updatedAt: serverTimestamp(),
        }),
      );
      await assertFails(
        updateDoc(doc(db, 'users/alice/recipes/no_created'), {
          title: '後付け',
          createdAt: otherTime,
          updatedAt: serverTimestamp(),
        }),
      );
      await assertFails(
        updateDoc(doc(db, 'users/alice/recipes/with_created'), {
          title: 'updatedAt無し',
        }),
      );
    });
  });

  describe('users / monthlyAiUsage', () => {
    const formatYm = (date) =>
      `${date.getUTCFullYear()}-${String(date.getUTCMonth() + 1).padStart(2, '0')}`;
    const addUtcMonths = (date, offset) =>
      new Date(Date.UTC(date.getUTCFullYear(), date.getUTCMonth() + offset, 15));

    const now = new Date();
    const currentYm = formatYm(now);
    const prevYm = formatYm(addUtcMonths(now, -1));
    const twoMonthsAgoYm = formatYm(addUtcMonths(now, -2));

    it('未認証ユーザー・他ユーザーによる create / update は拒否される', async () => {
      const unauthDb = testEnv.unauthenticatedContext().firestore();
      const bobDb = testEnv.authenticatedContext('bob').firestore();
      const validPayload = {
        monthlyAiUsage: {
          yearMonth: currentYm,
          extractCount: 0,
          imageGenCount: 0,
          nutritionCount: 0,
        },
        createdAt: serverTimestamp(),
        updatedAt: serverTimestamp(),
      };

      await assertFails(setDoc(doc(unauthDb, 'users/alice'), validPayload));
      await assertFails(setDoc(doc(bobDb, 'users/alice'), validPayload));

      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        await setDoc(doc(ctx.firestore(), 'users/alice'), {
          monthlyAiUsage: {
            yearMonth: currentYm,
            extractCount: 0,
            imageGenCount: 0,
            nutritionCount: 0,
          },
          createdAt: Timestamp.fromDate(now),
          updatedAt: Timestamp.fromDate(now),
        });
      });

      const updatePayload = {
        monthlyAiUsage: {
          yearMonth: currentYm,
          extractCount: 1,
          imageGenCount: 0,
          nutritionCount: 0,
        },
        updatedAt: serverTimestamp(),
      };
      await assertFails(updateDoc(doc(unauthDb, 'users/alice'), updatePayload));
      await assertFails(updateDoc(doc(bobDb, 'users/alice'), updatePayload));
    });

    it('初回作成は全カウント0で許可され、非0開始・必須欠落・余剰フィールド・不正yearMonthは拒否される', async () => {
      const db = testEnv.authenticatedContext('alice').firestore();
      const userRef = doc(db, 'users/alice');

      // 非0開始は拒否
      await assertFails(
        setDoc(userRef, {
          monthlyAiUsage: {
            yearMonth: currentYm,
            extractCount: 1,
            imageGenCount: 0,
            nutritionCount: 0,
          },
          createdAt: serverTimestamp(),
          updatedAt: serverTimestamp(),
        }),
      );

      // 不正な yearMonth 形式は拒否
      for (const badYm of ['2027-13', '2027-1', 'invalid']) {
        await assertFails(
          setDoc(userRef, {
            monthlyAiUsage: {
              yearMonth: badYm,
              extractCount: 0,
              imageGenCount: 0,
              nutritionCount: 0,
            },
            createdAt: serverTimestamp(),
            updatedAt: serverTimestamp(),
          }),
        );
      }

      // 必須フィールド欠落は拒否
      await assertFails(
        setDoc(userRef, {
          monthlyAiUsage: {
            yearMonth: currentYm,
            extractCount: 0,
            imageGenCount: 0,
          },
          createdAt: serverTimestamp(),
          updatedAt: serverTimestamp(),
        }),
      );

      // 余剰フィールド追加は拒否
      await assertFails(
        setDoc(userRef, {
          monthlyAiUsage: {
            yearMonth: currentYm,
            extractCount: 0,
            imageGenCount: 0,
            nutritionCount: 0,
            extraField: 1,
          },
          createdAt: serverTimestamp(),
          updatedAt: serverTimestamp(),
        }),
      );

      // 正常作成は許可
      await assertSucceeds(
        setDoc(userRef, {
          monthlyAiUsage: {
            yearMonth: currentYm,
            extractCount: 0,
            imageGenCount: 0,
            nutritionCount: 0,
          },
          createdAt: serverTimestamp(),
          updatedAt: serverTimestamp(),
        }),
      );
    });

    it('同月の加算更新と月替わりリセット更新を許可し、同月の減少・yearMonth往復リセット・未来月ジャンプは拒否する', async () => {
      const initialTime = Timestamp.fromDate(addUtcMonths(now, -1));
      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        await setDoc(doc(ctx.firestore(), 'users/alice'), {
          monthlyAiUsage: {
            yearMonth: prevYm,
            extractCount: 2,
            imageGenCount: 3,
            nutritionCount: 1,
          },
          createdAt: initialTime,
          updatedAt: initialTime,
        });
      });

      const db = testEnv.authenticatedContext('alice').firestore();
      const userRef = doc(db, 'users/alice');

      // 未来月ジャンプ（リセット回避）は拒否
      await assertFails(
        updateDoc(userRef, {
          monthlyAiUsage: {
            yearMonth: '2099-01',
            extractCount: 0,
            imageGenCount: 0,
            nutritionCount: 0,
          },
          updatedAt: serverTimestamp(),
        }),
      );

      // 過去月への巻き戻し（リセット回避）は拒否
      await assertFails(
        updateDoc(userRef, {
          monthlyAiUsage: {
            yearMonth: twoMonthsAgoYm,
            extractCount: 0,
            imageGenCount: 0,
            nutritionCount: 0,
          },
          updatedAt: serverTimestamp(),
        }),
      );

      // 月替わりリセット＋加算（前月→当月）は許可
      await assertSucceeds(
        updateDoc(userRef, {
          monthlyAiUsage: {
            yearMonth: currentYm,
            extractCount: 2,
            imageGenCount: 3,
            nutritionCount: 1,
          },
          updatedAt: serverTimestamp(),
        }),
      );

      // 同月（当月）の各カウント減少は拒否
      await assertFails(
        updateDoc(userRef, {
          monthlyAiUsage: {
            yearMonth: currentYm,
            extractCount: 1,
            imageGenCount: 3,
            nutritionCount: 1,
          },
          updatedAt: serverTimestamp(),
        }),
      );
      await assertFails(
        updateDoc(userRef, {
          monthlyAiUsage: {
            yearMonth: currentYm,
            extractCount: 2,
            imageGenCount: 2,
            nutritionCount: 1,
          },
          updatedAt: serverTimestamp(),
        }),
      );
      await assertFails(
        updateDoc(userRef, {
          monthlyAiUsage: {
            yearMonth: currentYm,
            extractCount: 2,
            imageGenCount: 3,
            nutritionCount: 0,
          },
          updatedAt: serverTimestamp(),
        }),
      );

      // 当月の増加は許可
      await assertSucceeds(
        updateDoc(userRef, {
          monthlyAiUsage: {
            yearMonth: currentYm,
            extractCount: 3,
            imageGenCount: 3,
            nutritionCount: 1,
          },
          updatedAt: serverTimestamp(),
        }),
      );

      // 当月から前月へ巻き戻しての往復リセットは拒否
      await assertFails(
        updateDoc(userRef, {
          monthlyAiUsage: {
            yearMonth: prevYm,
            extractCount: 0,
            imageGenCount: 0,
            nutritionCount: 0,
          },
          updatedAt: serverTimestamp(),
        }),
      );
    });

    it('既存の monthlyAiUsage が不正な型でも有効な当月データでリカバリ更新できる', async () => {
      const initialTime = Timestamp.fromDate(now);
      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        await setDoc(doc(ctx.firestore(), 'users/alice'), {
          monthlyAiUsage: 'invalid',
          createdAt: initialTime,
          updatedAt: initialTime,
        });
      });

      const db = testEnv.authenticatedContext('alice').firestore();
      const userRef = doc(db, 'users/alice');

      // リカバリでも未来月ジャンプは拒否
      await assertFails(
        updateDoc(userRef, {
          monthlyAiUsage: {
            yearMonth: '2099-01',
            extractCount: 0,
            imageGenCount: 1,
            nutritionCount: 0,
          },
          updatedAt: serverTimestamp(),
        }),
      );

      // 有効な当月データでの上書きリカバリは許可
      await assertSucceeds(
        updateDoc(userRef, {
          monthlyAiUsage: {
            yearMonth: currentYm,
            extractCount: 0,
            imageGenCount: 1,
            nutritionCount: 0,
          },
          updatedAt: serverTimestamp(),
        }),
      );
    });

    it('既存の monthlyAiUsage を deleteField() で削除する更新は拒否される', async () => {
      const initialTime = Timestamp.fromDate(now);
      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        await setDoc(doc(ctx.firestore(), 'users/alice'), {
          monthlyAiUsage: {
            yearMonth: currentYm,
            extractCount: 5,
            imageGenCount: 3,
            nutritionCount: 1,
          },
          createdAt: initialTime,
          updatedAt: initialTime,
        });
      });

      const db = testEnv.authenticatedContext('alice').firestore();
      const userRef = doc(db, 'users/alice');

      await assertFails(
        updateDoc(userRef, {
          monthlyAiUsage: deleteField(),
          updatedAt: serverTimestamp(),
        }),
      );
    });

    it('個別カウントが欠落・非整数の既存データでも正常なカウント減少は防ぎつつリカバリ更新できる', async () => {
      const initialTime = Timestamp.fromDate(now);
      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        await setDoc(doc(ctx.firestore(), 'users/alice'), {
          monthlyAiUsage: {
            yearMonth: currentYm,
            extractCount: 'bad',
            imageGenCount: 3,
            // nutritionCount は欠落
          },
          createdAt: initialTime,
          updatedAt: initialTime,
        });
      });

      const db = testEnv.authenticatedContext('alice').firestore();
      const userRef = doc(db, 'users/alice');

      // 正常な整数である imageGenCount の減少は拒否
      await assertFails(
        updateDoc(userRef, {
          monthlyAiUsage: {
            yearMonth: currentYm,
            extractCount: 1,
            imageGenCount: 2,
            nutritionCount: 0,
          },
          updatedAt: serverTimestamp(),
        }),
      );

      // 非整数・欠落フィールドはリカバリしつつ imageGenCount >= 3 なら許可
      await assertSucceeds(
        updateDoc(userRef, {
          monthlyAiUsage: {
            yearMonth: currentYm,
            extractCount: 1,
            imageGenCount: 3,
            nutritionCount: 0,
          },
          updatedAt: serverTimestamp(),
        }),
      );
    });

    it('createdAt がない既存ドキュメントや updatedAt 省略時の更新を許可する', async () => {
      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        await setDoc(doc(ctx.firestore(), 'users/alice'), {
          displayName: 'Alice',
        });
      });

      const db = testEnv.authenticatedContext('alice').firestore();
      const userRef = doc(db, 'users/alice');

      await assertSucceeds(
        updateDoc(userRef, {
          monthlyAiUsage: {
            yearMonth: currentYm,
            extractCount: 1,
            imageGenCount: 0,
            nutritionCount: 0,
          },
        }),
      );
    });

    it('許容範囲外（2ヶ月前・2ヶ月後）の yearMonth への更新は拒否される', async () => {
      const initialTime = Timestamp.fromDate(now);
      const twoMonthsAgo = formatYearMonthUtc(
        new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() - 2, 15)),
      );
      const twoMonthsLater = formatYearMonthUtc(
        new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() + 2, 15)),
      );
      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        await setDoc(doc(ctx.firestore(), 'users/alice'), {
          monthlyAiUsage: {
            yearMonth: currentYm,
            extractCount: 1,
            imageGenCount: 0,
            nutritionCount: 0,
          },
          createdAt: initialTime,
          updatedAt: initialTime,
        });
      });

      const db = testEnv.authenticatedContext('alice').firestore();
      const userRef = doc(db, 'users/alice');

      await assertFails(
        updateDoc(userRef, {
          monthlyAiUsage: {
            yearMonth: twoMonthsAgo,
            extractCount: 0,
            imageGenCount: 0,
            nutritionCount: 0,
          },
          updatedAt: serverTimestamp(),
        }),
      );
      await assertFails(
        updateDoc(userRef, {
          monthlyAiUsage: {
            yearMonth: twoMonthsLater,
            extractCount: 0,
            imageGenCount: 0,
            nutritionCount: 0,
          },
          updatedAt: serverTimestamp(),
        }),
      );
    });
  });

  describe('folders', () => {
    it('未認証ユーザー・他ユーザーはフォルダを読み書き・削除できない', async () => {
      const initialTime = Timestamp.fromDate(new Date('2026-12-01T00:00:00Z'));
      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        await setDoc(
          doc(ctx.firestore(), 'users/alice/folders/f1'),
          validFolderData({
            createdAt: initialTime,
            updatedAt: initialTime,
          }),
        );
      });

      const unauthDb = testEnv.unauthenticatedContext().firestore();
      const bobDb = testEnv.authenticatedContext('bob').firestore();
      for (const db of [unauthDb, bobDb]) {
        const ref = doc(db, 'users/alice/folders/f1');
        const newRef = doc(db, 'users/alice/folders/f2');
        await assertFails(getDoc(ref));
        await assertFails(setDoc(newRef, validFolderData({ id: 'f2' })));
        await assertFails(
          updateDoc(ref, {
            name: '改ざん',
            updatedAt: serverTimestamp(),
          }),
        );
        await assertFails(deleteDoc(ref));
      }
    });

    it('正常なフォルダを作成でき、8桁HEXカラーや100文字の名前も許可される', async () => {
      const db = testEnv.authenticatedContext('alice').firestore();
      await assertSucceeds(
        setDoc(doc(db, 'users/alice/folders/f1'), validFolderData()),
      );
      await assertSucceeds(
        setDoc(
          doc(db, 'users/alice/folders/f2'),
          validFolderData({
            id: 'f2',
            name: 'あ'.repeat(100),
            colorHex: '#FFD8603C',
            sortOrder: 1,
          }),
        ),
      );
    });

    it('create 時に id 不一致・余剰フィールド・不正な各フィールドは拒否される', async () => {
      const db = testEnv.authenticatedContext('alice').firestore();
      const past = Timestamp.fromDate(new Date('2026-01-01T00:00:00Z'));

      // id と folderId の不一致 / null
      await assertFails(
        setDoc(
          doc(db, 'users/alice/folders/f1'),
          validFolderData({ id: 'different' }),
        ),
      );
      await assertFails(
        setDoc(
          doc(db, 'users/alice/folders/f1'),
          validFolderData({ id: null }),
        ),
      );

      // 余剰フィールド
      await assertFails(
        setDoc(
          doc(db, 'users/alice/folders/f1'),
          validFolderData({ extraField: 'nope' }),
        ),
      );

      // name 必須欠落・空・空白のみ・101文字
      const noName = validFolderData();
      delete noName.name;
      await assertFails(setDoc(doc(db, 'users/alice/folders/f1'), noName));
      for (const badName of ['', '   ', '\t\n', 'a'.repeat(101), null]) {
        await assertFails(
          setDoc(
            doc(db, 'users/alice/folders/f1'),
            validFolderData({ name: badName }),
          ),
        );
      }

      // iconName 許可リスト外・空文字・51文字・非string
      for (const badIcon of ['unknown_icon', '', 'i'.repeat(51), null]) {
        await assertFails(
          setDoc(
            doc(db, 'users/alice/folders/f1'),
            validFolderData({ iconName: badIcon }),
          ),
        );
      }

      // colorHex 不正形式
      for (const badColor of [
        'red',
        'D8603C',
        '#12345',
        '#1234567',
        '#123456789',
        '#GGG000',
        '',
        null,
      ]) {
        await assertFails(
          setDoc(
            doc(db, 'users/alice/folders/f1'),
            validFolderData({ colorHex: badColor }),
          ),
        );
      }

      // sortOrder 欠落・負値・小数・文字列・null
      const noSortOrder = validFolderData();
      delete noSortOrder.sortOrder;
      await assertFails(
        setDoc(doc(db, 'users/alice/folders/f1'), noSortOrder),
      );
      for (const badOrder of [-1, 1.5, '0', null]) {
        await assertFails(
          setDoc(
            doc(db, 'users/alice/folders/f1'),
            validFolderData({ sortOrder: badOrder }),
          ),
        );
      }

      // createdAt / updatedAt の欠落・serverTimestamp 以外
      const noCreated = validFolderData();
      delete noCreated.createdAt;
      await assertFails(setDoc(doc(db, 'users/alice/folders/f1'), noCreated));
      const noUpdated = validFolderData();
      delete noUpdated.updatedAt;
      await assertFails(setDoc(doc(db, 'users/alice/folders/f1'), noUpdated));
      await assertFails(
        setDoc(
          doc(db, 'users/alice/folders/f1'),
          validFolderData({ createdAt: past }),
        ),
      );
      await assertFails(
        setDoc(
          doc(db, 'users/alice/folders/f1'),
          validFolderData({ updatedAt: past }),
        ),
      );
    });

    it('正常な update / reorder / delete を許可する', async () => {
      const initialTime = Timestamp.fromDate(new Date('2026-12-01T00:00:00Z'));
      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        await setDoc(
          doc(ctx.firestore(), 'users/alice/folders/f1'),
          validFolderData({
            createdAt: initialTime,
            updatedAt: initialTime,
          }),
        );
      });

      const db = testEnv.authenticatedContext('alice').firestore();
      const ref = doc(db, 'users/alice/folders/f1');

      // toEditableFirestoreMap() 相当の更新
      await assertSucceeds(
        updateDoc(ref, {
          name: '洋食',
          iconName: 'restaurant',
          colorHex: '#2E7D32',
          updatedAt: serverTimestamp(),
        }),
      );

      // reorderFolders() 相当の更新
      await assertSucceeds(
        updateDoc(ref, {
          sortOrder: 3,
          updatedAt: serverTimestamp(),
        }),
      );

      // 削除
      await assertSucceeds(deleteDoc(ref));
    });

    it('update 時に不正値・余剰フィールド・id不一致・createdAt/updatedAt改ざんは拒否される', async () => {
      const initialTime = Timestamp.fromDate(new Date('2026-12-01T00:00:00Z'));
      const otherTime = Timestamp.fromDate(new Date('2026-12-02T00:00:00Z'));
      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        const adminDb = ctx.firestore();
        await setDoc(
          doc(adminDb, 'users/alice/folders/f1'),
          validFolderData({
            createdAt: initialTime,
            updatedAt: initialTime,
          }),
        );
        const noCreated = validFolderData({
          id: 'f_no_created',
          updatedAt: initialTime,
        });
        delete noCreated.createdAt;
        await setDoc(
          doc(adminDb, 'users/alice/folders/f_no_created'),
          noCreated,
        );
        const noName = validFolderData({
          id: 'f_no_name',
          createdAt: initialTime,
          updatedAt: initialTime,
        });
        delete noName.name;
        await setDoc(doc(adminDb, 'users/alice/folders/f_no_name'), noName);
      });

      const db = testEnv.authenticatedContext('alice').firestore();
      const ref = doc(db, 'users/alice/folders/f1');

      // 余剰フィールド
      await assertFails(
        updateDoc(ref, {
          extraField: 'nope',
          updatedAt: serverTimestamp(),
        }),
      );

      // id 不一致
      await assertFails(
        updateDoc(ref, {
          id: 'other',
          updatedAt: serverTimestamp(),
        }),
      );

      // name 空・空白・101文字
      for (const badName of ['', '   ', 'a'.repeat(101)]) {
        await assertFails(
          updateDoc(ref, {
            name: badName,
            updatedAt: serverTimestamp(),
          }),
        );
      }

      // name 欠落の既存ドキュメントに対する更新（reorderFolders 相当の部分更新）
      await assertFails(
        updateDoc(doc(db, 'users/alice/folders/f_no_name'), {
          sortOrder: 1,
          updatedAt: serverTimestamp(),
        }),
      );

      // iconName 許可リスト外・空文字・51文字・非string
      for (const badIcon of ['unknown_icon', '', 'i'.repeat(51), null]) {
        await assertFails(
          updateDoc(ref, {
            iconName: badIcon,
            updatedAt: serverTimestamp(),
          }),
        );
      }

      // colorHex 不正形式
      await assertFails(
        updateDoc(ref, {
          colorHex: 'invalid',
          updatedAt: serverTimestamp(),
        }),
      );

      // sortOrder 負値
      await assertFails(
        updateDoc(ref, {
          sortOrder: -1,
          updatedAt: serverTimestamp(),
        }),
      );

      // createdAt の変更・後付け
      await assertFails(
        updateDoc(ref, {
          name: '変更',
          createdAt: otherTime,
          updatedAt: serverTimestamp(),
        }),
      );
      await assertFails(
        updateDoc(doc(db, 'users/alice/folders/f_no_created'), {
          name: '後付け',
          createdAt: otherTime,
          updatedAt: serverTimestamp(),
        }),
      );

      // updatedAt 欠落 / serverTimestamp 以外
      await assertFails(updateDoc(ref, { name: 'updatedAt無し' }));
      await assertFails(
        updateDoc(ref, {
          name: 'updatedAt過去',
          updatedAt: otherTime,
        }),
      );
    });
  });
});
