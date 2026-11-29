/**
 * Standalone provisioning script for Admin Accounts & Wallet.
 * Sets Firebase Authentication custom claims `{ admin: true }` and
 * initializes the admin Firestore user and wallet documents.
 *
 * Run with: node seed_admin.js
 */

const admin = require("firebase-admin");

if (!admin.apps.length) {
  admin.initializeApp();
}

const db = admin.firestore();
const auth = admin.auth();

const ADMIN_EMAIL = process.env.ADMIN_EMAIL || "palenciajerjer28@gmail.com";
const ADMIN_PORTAL_EMAIL =
  process.env.ADMIN_PORTAL_EMAIL || "admin-portal@lendly.internal";
// Meets Firebase Auth 6+ char rule
const DEFAULT_AUTH_PASSWORD =
  process.env.ADMIN_DEFAULT_PASSWORD || "Lendly@Admin2024!";

/**
 * Ensures a Firebase Auth user exists for the given admin email,
 * marks the email verified, and assigns `{ admin: true }` custom claims.
 * @param {string} email Admin email address
 * @param {string} displayName Display name for Auth profile
 * @return {Promise<admin.auth.UserRecord|null>}
 */
async function ensureAdminAuthUser(email, displayName) {
  let userRecord = null;
  try {
    userRecord = await auth.getUserByEmail(email);
    console.log(`[Seed] Firebase Auth user already exists: ${userRecord.uid}`);
    if (!userRecord.emailVerified) {
      userRecord = await auth.updateUser(userRecord.uid, {emailVerified: true});
    }
  } catch (err) {
    if (err.code === "auth/user-not-found") {
      userRecord = await auth.createUser({
        email: email,
        password: DEFAULT_AUTH_PASSWORD,
        displayName: displayName,
        emailVerified: true,
      });
      console.log(`[Seed] Created Firebase Auth user: ${userRecord.uid}`);
    } else {
      console.warn(`[Seed] Auth lookup notice (${email}): ${err.message}`);
    }
  }

  if (userRecord && userRecord.uid) {
    await auth.setCustomUserClaims(userRecord.uid, {admin: true});
    console.log(
        `[Seed] Set custom claims { admin: true } for ${email} ` +
        `(${userRecord.uid})`,
    );
  }

  return userRecord;
}

/**
 * Seeds admin accounts, custom claims, Firestore user, and dedicated wallet.
 * @return {Promise<void>}
 */
async function seedAdmin() {
  console.log(
      `[Seed] Provisioning Admin accounts & wallet for: ` +
      `${ADMIN_PORTAL_EMAIL} / ${ADMIN_EMAIL}...`,
  );

  // 1. Firebase Auth users with { admin: true } custom claims
  const portalUser = await ensureAdminAuthUser(
      ADMIN_PORTAL_EMAIL,
      "Lendly Admin Portal",
  );
  const userRecord = await ensureAdminAuthUser(
      ADMIN_EMAIL,
      "Lendly Admin",
  );

  // 2. Firestore User Document: users/{ADMIN_EMAIL}
  const userRef = db.collection("users").doc(ADMIN_EMAIL);
  const userDoc = await userRef.get();
  if (!userDoc.exists) {
    await userRef.set({
      email: ADMIN_EMAIL,
      displayName: "Lendly Admin",
      role: "admin",
      isAdmin: true,
      balance: 0.0,
      totalFeesCollected: 0.0,
      isVerified: true,
      accountType: "admin",
      joinedAt: admin.firestore.FieldValue.serverTimestamp(),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    console.log(`[Seed] Created user document: users/${ADMIN_EMAIL}`);
  } else {
    await userRef.set({
      role: "admin",
      isAdmin: true,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, {merge: true});
    console.log(`[Seed] Updated role: "admin" on users/${ADMIN_EMAIL}`);
  }

  // Ensure users/{uid} mirrors admin metadata for each Auth user
  if (userRecord && userRecord.uid) {
    await db.collection("users").doc(userRecord.uid).set({
      email: ADMIN_EMAIL,
      displayName: "Lendly Admin",
      role: "admin",
      isAdmin: true,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, {merge: true});
  }

  if (portalUser && portalUser.uid) {
    await db.collection("users").doc(portalUser.uid).set({
      email: ADMIN_PORTAL_EMAIL,
      displayName: "Lendly Admin Portal",
      role: "admin",
      isAdmin: true,
      isVerified: true,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, {merge: true});
  }

  // 3. Firestore Wallet Document: wallets/{ADMIN_EMAIL}
  const walletRef = db.collection("wallets").doc(ADMIN_EMAIL);
  const walletDoc = await walletRef.get();
  if (!walletDoc.exists) {
    await walletRef.set({
      balance: 0.0,
      availableBalance: 0.0,
      totalFeesCollected: 0.0,
      totalCommission: 0.0,
      role: "admin",
      email: ADMIN_EMAIL,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    console.log(
        `[Seed] Initialized wallet: wallets/${ADMIN_EMAIL} ` +
        "(balance: 0.0, totalFeesCollected: 0.0)",
    );
  } else {
    console.log(`[Seed] Wallet already exists: wallets/${ADMIN_EMAIL}`);
  }

  // 4. Ensure legacy admin_wallet/main document exists
  const legacyRef = db.collection("admin_wallet").doc("main");
  const legacyDoc = await legacyRef.get();
  if (!legacyDoc.exists) {
    await legacyRef.set({
      balance: 0.0,
      totalCommission: 0.0,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    console.log("[Seed] Initialized legacy admin_wallet/main document");
  }

  console.log("[Seed] Completed successfully! Credentials mapping:");
  console.log(`       Admin Portal Auth: ${ADMIN_PORTAL_EMAIL}`);
  console.log(`       Admin Wallet Auth: ${ADMIN_EMAIL}`);
}

seedAdmin().catch((err) => {
  console.error("[Seed] Error provisioning admin:", err);
  process.exit(1);
});
