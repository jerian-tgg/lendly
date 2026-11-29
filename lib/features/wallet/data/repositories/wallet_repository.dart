import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import '../../domain/entities/wallet.dart';
import '../../domain/entities/wallet_transaction.dart';

class WalletRepository {
  static const String adminEmail = 'palenciajerjer28@gmail.com';

  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseFunctions _functions = FirebaseFunctions.instance;

  Stream<Wallet> getWalletStream(String userId) {
    return _firestore.collection('wallets').doc(userId).snapshots().map((doc) {
      return Wallet.fromFirestore(userId, doc.data());
    });
  }

  Stream<List<WalletTransaction>> getTransactionsStream(String userId) {
    return _firestore
        .collection('wallets')
        .doc(userId)
        .collection('transactions')
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((snapshot) {
      return snapshot.docs
          .map((doc) => WalletTransaction.fromFirestore(doc.id, doc.data()))
          .toList();
    });
  }

  /// Initiates a Stripe Cash-In session via Cloud Functions.
  Future<Map<String, dynamic>> createCashInSession(double amount) async {
    final result = await _functions.httpsCallable('createStripeCashInSession').call({
      'amount': amount,
    });
    return Map<String, dynamic>.from(result.data as Map);
  }

  /// Accepts a rental request and holds funds in escrow atomically via Cloud Functions.
  /// All wallet, transaction, and admin ledger writes are executed server-side.
  Future<void> acceptRentalRequest(String convoId) async {
    await _functions.httpsCallable('acceptRentalRequest').call({
      'convoId': convoId,
    });
  }

  /// Cancels a rental and refunds any held escrow to the borrower atomically via Cloud Functions.
  Future<void> cancelOrRefundRental(String convoId, [String? reason]) async {
    await _functions.httpsCallable('cancelOrRefundRental').call({
      'convoId': convoId,
      'reason': reason,
    });
  }

  /// Completes a rental and atomically settles 90% lender payout / 10% admin commission
  /// server-side via Cloud Functions. Surfaces [FirebaseFunctionsException] to the caller.
  Future<void> completeRental(String convoId) async {
    await _functions.httpsCallable('completeRental').call({
      'convoId': convoId,
    });
  }

  /// Initializes/seeds the admin wallet and reconciles any completed rentals
  /// server-side via Cloud Functions (Admin only).
  Future<void> seedAdminWallet() async {
    await _functions.httpsCallable('seedAdminWallet').call();
  }

  /// Triggers server-side reconciliation of completed rentals and admin ledger
  /// via Cloud Functions (Admin only). Never mutates wallet or ledger documents from the client.
  Future<void> reconcileRentalsAndAdminLedger() async {
    await _functions.httpsCallable('seedAdminWallet').call();
  }
}
