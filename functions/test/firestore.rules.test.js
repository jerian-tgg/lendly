const fs = require("fs");
const path = require("path");
const {describe, it, before, after, beforeEach} = require("node:test");
const {
  initializeTestEnvironment,
  assertFails,
  assertSucceeds,
} = require("@firebase/rules-unit-testing");
const {
  collection,
  doc,
  getDoc,
  getDocs,
  query,
  setDoc,
  updateDoc,
  deleteDoc,
  where,
} = require("firebase/firestore");

const PROJECT_ID = "lendly-rules-test";
const RULES_PATH = path.resolve(__dirname, "../../firebase/firestore.rules");

describe("Firestore Security Rules", () => {
  let testEnv;

  before(async () => {
    const rules = fs.readFileSync(RULES_PATH, "utf8");
    const emulatorHost = process.env.FIRESTORE_EMULATOR_HOST || "";
    const parts = emulatorHost.split(":");
    const host = parts[0] || "127.0.0.1";
    const port = parts[1] ? Number(parts[1]) : 8080;

    testEnv = await initializeTestEnvironment({
      projectId: PROJECT_ID,
      firestore: {
        rules,
        host,
        port,
      },
    });
  });

  after(async () => {
    if (testEnv) {
      await testEnv.cleanup();
    }
  });

  beforeEach(async () => {
    await testEnv.clearFirestore();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      await setDoc(doc(db, "users", "alice"), {
        firstName: "Alice",
        lastName: "Santos",
        email: "alice@example.com",
        balance: 500,
        trustScore: 80,
        isBlocked: false,
      });
      await setDoc(doc(db, "users", "bob"), {
        firstName: "Bob",
        lastName: "Reyes",
        email: "bob@example.com",
        balance: 200,
        isBlocked: false,
      });
      await setDoc(doc(db, "users", "appraiser_1"), {
        firstName: "Pro",
        lastName: "Appraiser",
        email: "appraiser@example.com",
        isAppraiser: true,
        businessVerificationStatus: "approved",
      });
      await setDoc(doc(db, "items", "item_1"), {
        ownerId: "bob",
        name: "Sony A7 III",
        price: 500,
        appraisalStatus: "pending",
      });
      await setDoc(doc(db, "business_applications", "app_1"), {
        userId: "alice",
        businessName: "Alice Appraisals",
        status: "pending",
      });
      await setDoc(doc(db, "wallets", "alice"), {
        availableBalance: 500,
        escrowBalance: 0,
      });
      await setDoc(doc(db, "wallets", "alice", "transactions", "tx_1"), {
        type: "cash_in",
        amount: 500,
      });
      await setDoc(doc(db, "wallets", "alice", "wallet_logs", "log_1"), {
        type: "escrow_hold",
        amount: 100,
      });
      await setDoc(doc(db, "admin_wallet", "main"), {
        balance: 100,
        totalCommission: 100,
      });
      await setDoc(doc(db, "admin_wallet", "main", "ledger", "fee_1"), {
        type: "service_fee",
        amount: 50,
      });
      await setDoc(doc(db, "stripe_events", "evt_1"), {
        processed: true,
      });
      await setDoc(doc(db, "didit_events", "didit_1"), {
        status: "Approved",
      });
      await setDoc(doc(db, "conversations", "alice_bob"), {
        participants: ["alice", "bob"],
        approved: true,
        lastMessageText: "Hello",
      });
      await setDoc(
          doc(db, "conversations", "alice_bob", "messages", "msg_1"),
          {
            senderId: "alice",
            text: "Hello",
          },
      );
      await setDoc(doc(db, "conversations", "auto_generated_convo_id"), {
        participants: ["alice", "bob"],
        approved: false,
      });
      await setDoc(
          doc(db, "conversations", "auto_generated_convo_id", "messages", "m1"),
          {
            senderId: "bob",
            text: "Legacy ID chat",
          },
      );
    });
  });

  it("blocks regular users from setting privileged fields on self",
      async () => {
        const aliceDb = testEnv.authenticatedContext("alice", {
          email: "alice@example.com",
          email_verified: true,
        }).firestore();

        const restrictedUpdates = [
          {isBlocked: true},
          {isAdmin: true},
          {role: "admin"},
          {balance: 999999},
          {totalFeesCollected: 999999},
          {trustScore: 100},
          {trustScoreStats: {averageRating: 5}},
          {trustScorePenalty: 0},
        ];

        for (const payload of restrictedUpdates) {
          await assertFails(updateDoc(doc(aliceDb, "users", "alice"), payload));
        }

        // Also block creating a new user profile with privileged fields
        const charlieDb = testEnv.authenticatedContext("charlie", {
          email: "charlie@example.com",
          email_verified: true,
        }).firestore();

        for (const payload of restrictedUpdates) {
          await assertFails(setDoc(doc(charlieDb, "users", "charlie"), {
            firstName: "Charlie",
            ...payload,
          }));
        }
      });

  it("blocks regular users from modifying another user document", async () => {
    const aliceDb = testEnv.authenticatedContext("alice", {
      email: "alice@example.com",
      email_verified: true,
    }).firestore();

    await assertFails(updateDoc(doc(aliceDb, "users", "bob"), {
      isBlocked: true,
    }));
    await assertFails(updateDoc(doc(aliceDb, "users", "bob"), {
      isAdmin: true,
      role: "admin",
      balance: 99999,
    }));
    await assertFails(updateDoc(doc(aliceDb, "users", "bob"), {
      firstName: "Hacked",
    }));
    await assertFails(deleteDoc(doc(aliceDb, "users", "bob")));
  });

  it("allows regular users to create and update safe own profile fields",
      async () => {
        const aliceDb = testEnv.authenticatedContext("alice", {
          email: "alice@example.com",
          email_verified: true,
        }).firestore();

        await assertSucceeds(updateDoc(doc(aliceDb, "users", "alice"), {
          firstName: "Alicia",
          lastName: "Santos-Cruz",
          location: {lat: 14.5547, lng: 121.0244, name: "Makati"},
          photoURL: "https://example.com/alice.jpg",
        }));

        const charlieDb = testEnv.authenticatedContext("charlie", {
          email: "charlie@example.com",
          email_verified: true,
        }).firestore();

        await assertSucceeds(setDoc(doc(charlieDb, "users", "charlie"), {
          firstName: "Charlie",
          lastName: "Lim",
          email: "charlie@example.com",
          photoURL: "",
        }));
      });

  it("allows admin (custom claim) to block users & approve applications",
      async () => {
        const adminDb = testEnv.authenticatedContext("admin_uid", {
          admin: true,
          email: "ops@lendly.internal",
          email_verified: true,
        }).firestore();

        await assertSucceeds(updateDoc(doc(adminDb, "users", "bob"), {
          isBlocked: true,
        }));

        await assertSucceeds(
            updateDoc(doc(adminDb, "business_applications", "app_1"), {
              status: "approved",
              reviewedBy: "admin_uid",
            }),
        );

        // Verified prototype admin portal email fallback also works
        const portalDb = testEnv.authenticatedContext("portal_uid", {
          email: "admin-portal@lendly.internal",
          email_verified: true,
        }).firestore();

        await assertSucceeds(updateDoc(doc(portalDb, "users", "bob"), {
          isBlocked: false,
        }));
      });

  it("rejects removed Gmail/legacy admin emails & unverified admin fallbacks",
      async () => {
        const unverifiedPortalDb = testEnv.authenticatedContext("fake_portal", {
          email: "admin-portal@lendly.internal",
          email_verified: false,
        }).firestore();

        await assertFails(updateDoc(doc(unverifiedPortalDb, "users", "bob"), {
          isBlocked: true,
        }));

        const personalGmailDb = testEnv.authenticatedContext("personal_dev", {
          email: "palenciajerjer28@gmail.com",
          email_verified: true,
        }).firestore();

        await assertFails(updateDoc(doc(personalGmailDb, "users", "bob"), {
          isBlocked: true,
        }));

        const legacyAdminDb = testEnv.authenticatedContext("legacy_admin", {
          email: "admin@lendly.com",
          email_verified: true,
        }).firestore();

        await assertFails(updateDoc(doc(legacyAdminDb, "users", "bob"), {
          isBlocked: true,
        }));

        // Regular user cannot approve business applications
        const aliceDb = testEnv.authenticatedContext("alice", {
          email: "alice@example.com",
          email_verified: true,
        }).firestore();

        await assertFails(
            updateDoc(doc(aliceDb, "business_applications", "app_1"), {
              status: "approved",
            }),
        );
      });

  it("blocks ALL client writes to wallets, admin_wallet, and webhook logs",
      async () => {
        const aliceDb = testEnv.authenticatedContext("alice", {
          email: "alice@example.com",
          email_verified: true,
        }).firestore();
        const adminDb = testEnv.authenticatedContext("admin_uid", {
          admin: true,
          email: "admin-portal@lendly.internal",
          email_verified: true,
        }).firestore();

        const contexts = [aliceDb, adminDb];
        for (const db of contexts) {
          // wallets/*
          await assertFails(setDoc(doc(db, "wallets", "alice"), {
            availableBalance: 99999,
          }));
          await assertFails(updateDoc(doc(db, "wallets", "alice"), {
            availableBalance: 99999,
          }));
          await assertFails(deleteDoc(doc(db, "wallets", "alice")));

          // wallets/*/transactions/*
          await assertFails(
              setDoc(doc(db, "wallets", "alice", "transactions", "fake_tx"), {
                amount: 9999,
              }),
          );
          await assertFails(
              updateDoc(doc(db, "wallets", "alice", "transactions", "tx_1"), {
                amount: 9999,
              }),
          );
          await assertFails(
              deleteDoc(doc(db, "wallets", "alice", "transactions", "tx_1")),
          );

          // wallets/*/wallet_logs/*
          await assertFails(
              setDoc(doc(db, "wallets", "alice", "wallet_logs", "fake_log"), {
                amount: 9999,
              }),
          );
          await assertFails(
              updateDoc(doc(db, "wallets", "alice", "wallet_logs", "log_1"), {
                amount: 9999,
              }),
          );
          await assertFails(
              deleteDoc(doc(db, "wallets", "alice", "wallet_logs", "log_1")),
          );

          // admin_wallet/*
          await assertFails(setDoc(doc(db, "admin_wallet", "main"), {
            balance: 0,
          }));
          await assertFails(updateDoc(doc(db, "admin_wallet", "main"), {
            balance: 0,
          }));
          await assertFails(deleteDoc(doc(db, "admin_wallet", "main")));

          // admin_wallet/*/commissions/*
          await assertFails(
              setDoc(doc(db, "admin_wallet", "main", "commissions", "c_1"), {
                amount: 0,
              }),
          );

          // admin_wallet/*/ledger/*
          await assertFails(
              setDoc(doc(db, "admin_wallet", "main", "ledger", "fake_fee"), {
                amount: 0,
              }),
          );
          await assertFails(
              updateDoc(doc(db, "admin_wallet", "main", "ledger", "fee_1"), {
                amount: 0,
              }),
          );
          await assertFails(
              deleteDoc(doc(db, "admin_wallet", "main", "ledger", "fee_1")),
          );

          // stripe_events/* and didit_events/*
          await assertFails(getDoc(doc(db, "stripe_events", "evt_1")));
          await assertFails(setDoc(doc(db, "stripe_events", "evt_2"), {
            processed: true,
          }));
          await assertFails(deleteDoc(doc(db, "stripe_events", "evt_1")));

          await assertFails(getDoc(doc(db, "didit_events", "didit_1")));
          await assertFails(setDoc(doc(db, "didit_events", "didit_2"), {
            status: "Approved",
          }));
          await assertFails(deleteDoc(doc(db, "didit_events", "didit_1")));
        }
      });

  it("enforces read isolation on wallets and admin_wallet", async () => {
    const aliceDb = testEnv.authenticatedContext("alice", {
      email: "alice@example.com",
      email_verified: true,
    }).firestore();
    const bobDb = testEnv.authenticatedContext("bob", {
      email: "bob@example.com",
      email_verified: true,
    }).firestore();
    const adminDb = testEnv.authenticatedContext("admin_uid", {
      admin: true,
    }).firestore();

    // Owner can read own wallet & transactions
    await assertSucceeds(getDoc(doc(aliceDb, "wallets", "alice")));
    await assertSucceeds(
        getDoc(doc(aliceDb, "wallets", "alice", "transactions", "tx_1")),
    );

    // Other user cannot read Alice's wallet or admin_wallet
    await assertFails(getDoc(doc(bobDb, "wallets", "alice")));
    await assertFails(
        getDoc(doc(bobDb, "wallets", "alice", "transactions", "tx_1")),
    );
    await assertFails(getDoc(doc(bobDb, "admin_wallet", "main")));
    await assertFails(
        getDoc(doc(bobDb, "admin_wallet", "main", "ledger", "fee_1")),
    );

    // Admin can read wallets and admin_wallet
    await assertSucceeds(getDoc(doc(adminDb, "wallets", "alice")));
    await assertSucceeds(getDoc(doc(adminDb, "admin_wallet", "main")));
    await assertSucceeds(
        getDoc(doc(adminDb, "admin_wallet", "main", "ledger", "fee_1")),
    );
  });

  it("allows participants to list conversations & read/write messages",
      async () => {
        const aliceDb = testEnv.authenticatedContext("alice", {
          email: "alice@example.com",
          email_verified: true,
        }).firestore();
        const charlieDb = testEnv.authenticatedContext("charlie", {
          email: "charlie@example.com",
          email_verified: true,
        }).firestore();

        // Participant can query own conversations via participants array
        await assertSucceeds(getDocs(query(
            collection(aliceDb, "conversations"),
            where("participants", "array-contains", "alice"),
        )));

        // Participant can read & write messages in both deterministic and
        // non-deterministic conversation IDs
        await assertSucceeds(
            getDocs(collection(aliceDb, "conversations", "alice_bob",
                "messages")),
        );
        await assertSucceeds(
            setDoc(doc(aliceDb, "conversations", "alice_bob",
                "messages", "msg_2"), {
              senderId: "alice",
              text: "Hi Bob",
            }),
        );
        await assertSucceeds(
            getDocs(collection(aliceDb, "conversations",
                "auto_generated_convo_id", "messages")),
        );

        // Non-participant cannot list all conversations or read/write others'
        await assertFails(getDocs(collection(charlieDb, "conversations")));
        await assertFails(
            getDoc(doc(charlieDb, "conversations", "alice_bob")),
        );
        await assertFails(
            getDocs(collection(charlieDb, "conversations", "alice_bob",
                "messages")),
        );
      });

  it("allows approved appraisers to update only appraisal fields on items",
      async () => {
        const appraiserDb = testEnv.authenticatedContext("appraiser_1", {
          email: "appraiser@example.com",
          email_verified: true,
        }).firestore();
        const aliceDb = testEnv.authenticatedContext("alice", {
          email: "alice@example.com",
          email_verified: true,
        }).firestore();

        // Approved appraiser can record QR meetup & submit certification
        await assertSucceeds(updateDoc(doc(appraiserDb, "items", "item_1"), {
          isOwnerMeetupVerified: true,
          meetupVerificationMethod: "qr_scan",
          appraisalStatus: "in_review",
        }));
        await assertSucceeds(updateDoc(doc(appraiserDb, "items", "item_1"), {
          appraisalStatus: "certified",
          conditionGrade: "Mint / Like New",
          functionScore: 10,
          cosmeticScore: 9,
          certifiedByAppraiserId: "appraiser_1",
        }));

        // Appraiser CANNOT tamper with item price, ownerId, or delete the item
        await assertFails(updateDoc(doc(appraiserDb, "items", "item_1"), {
          price: 1,
        }));
        await assertFails(updateDoc(doc(appraiserDb, "items", "item_1"), {
          ownerId: "appraiser_1",
        }));
        await assertFails(deleteDoc(doc(appraiserDb, "items", "item_1")));

        // Regular user cannot self-promote to appraiser or certify items
        await assertFails(updateDoc(doc(aliceDb, "users", "alice"), {
          isAppraiser: true,
          businessVerificationStatus: "approved",
        }));
        await assertFails(updateDoc(doc(aliceDb, "items", "item_1"), {
          appraisalStatus: "certified",
        }));
      });

  it("allows regular users to submit/read reviews and violation reports",
      async () => {
        const aliceDb = testEnv.authenticatedContext("alice", {
          email: "alice@example.com",
          email_verified: true,
        }).firestore();

        // Submit and delete a review on another user's item
        await assertSucceeds(setDoc(doc(aliceDb, "reviews", "rev_1"), {
          reviewId: "rev_1",
          reviewerId: "alice",
          revieweeId: "bob",
          itemId: "item_1",
          rating: 5,
          comment: "Great camera!",
        }));
        await assertSucceeds(getDocs(query(
            collection(aliceDb, "reviews"),
            where("itemId", "==", "item_1"),
        )));
        await assertSucceeds(deleteDoc(doc(aliceDb, "reviews", "rev_1")));

        // Submit a violation report against another user / item
        await assertSucceeds(setDoc(doc(aliceDb, "reports", "rep_1"), {
          reporterId: "alice",
          targetId: "item_1",
          targetType: "item",
          reason: "Damaged/misrepresented item",
          status: "pending",
        }));

        // Admin can execute full report moderation workflow:
        // delete reported item, apply trustScorePenalty, mark report reviewed
        const adminDb = testEnv.authenticatedContext("admin_uid", {
          admin: true,
          email: "admin-portal@lendly.internal",
          email_verified: true,
        }).firestore();

        await assertSucceeds(deleteDoc(doc(adminDb, "items", "item_1")));
        await assertSucceeds(setDoc(doc(adminDb, "users", "bob"), {
          trustScore: 65,
          trustScorePenalty: 15,
          confirmedReportViolations: 1,
        }, {merge: true}));
        await assertSucceeds(updateDoc(doc(adminDb, "reports", "rep_1"), {
          status: "reviewed",
          moderationApplied: true,
          listingRemoved: true,
        }));

        // Non-admin cannot delete another user's item or penalize trustScore
        await assertFails(setDoc(doc(aliceDb, "users", "bob"), {
          trustScore: 0,
          trustScorePenalty: 50,
        }, {merge: true}));
      });
});
