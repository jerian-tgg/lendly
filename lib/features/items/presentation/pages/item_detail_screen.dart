import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart';
import 'package:lendly/core/constants/item_categories.dart';
import 'package:lendly/core/utils/convo_utils.dart';
import 'package:lendly/features/auth/presentation/pages/login.dart';
import 'package:lendly/core/utils/location_helper.dart';
import 'package:lendly/features/chat/presentation/pages/chat_screen.dart';
import 'package:lendly/features/items/presentation/pages/report_screen.dart';
import 'package:lendly/features/profile/presentation/pages/profile_page.dart';
import 'package:lendly/core/utils/image_utils.dart';
import 'package:lendly/features/appraisal/domain/models/appraisal_model.dart';
import 'package:lendly/features/appraisal/presentation/widgets/appraisal_form_dialog.dart';
import 'package:lendly/features/profile/presentation/widgets/review_dialog.dart';
import 'package:lendly/core/services/review_service.dart';

class ItemDetailScreen extends StatefulWidget {
  final Map<String, dynamic> itemData;
  final String itemId;

  const ItemDetailScreen({
    super.key,
    required this.itemData,
    required this.itemId,
  });

  @override
  State<ItemDetailScreen> createState() => _ItemDetailScreenState();
}

class _ItemDetailScreenState extends State<ItemDetailScreen> {
  DateTime? _startDate;
  DateTime? _endDate;
  int _currentImageIndex = 0;
  Map<String, dynamic>? _currentUserProfile;
  Stream<bool>? _hasBorrowedItemStream;

  @override
  void initState() {
    super.initState();
    _fetchCurrentUserProfile();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null && widget.itemId.isNotEmpty) {
      _hasBorrowedItemStream = ReviewService().watchHasBorrowedItem(
        userId: uid,
        itemId: widget.itemId,
      );
    }
  }

  Future<void> _fetchCurrentUserProfile() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      final doc = await FirebaseFirestore.instance.collection('users').doc(uid).get();
      if (doc.exists && mounted) {
        setState(() {
          _currentUserProfile = doc.data();
        });
      }
    }
  }

  void _openAppraisalDialog(BuildContext context, Map<String, dynamic> itemData) async {
    final appraiserSpecialty = _currentUserProfile?['specialization']?.toString();
    final itemCategory = (itemData['category'] ?? '').toString();
    if (!AppraisalModel.canAppraiseItem(
      appraiserSpecialty: appraiserSpecialty,
      itemCategory: itemCategory,
    )) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppraisalModel.getSpecialtyMismatchMessage(
              appraiserSpecialty: appraiserSpecialty,
              itemCategory: itemCategory,
            ),
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    final result = await showDialog<bool>(
      context: context,
      builder: (_) => AppraisalFormDialog(
        itemData: itemData,
        itemId: widget.itemId,
        isMeetupPreVerified: itemData['isOwnerMeetupVerified'] == true,
      ),
    );
    if (result == true && mounted) {
      setState(() {});
    }
  }

  Future<void> _messageOwnerToAppraise(
    BuildContext context,
    Map<String, dynamic> itemData,
    String ownerId,
    String ownerName,
  ) async {
    final currentUserId = FirebaseAuth.instance.currentUser?.uid ?? '';
    if (currentUserId.isEmpty) {
      _showLoginRequiredDialog(context, 'message the owner to appraise this item');
      return;
    }
    if (currentUserId == ownerId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Self-Appraisal Prohibited: You cannot appraise your own item listing.')),
      );
      return;
    }

    try {
      final userDoc = await FirebaseFirestore.instance.collection('users').doc(currentUserId).get();
      final userData = userDoc.data() ?? {};
      final businessName = (userData['businessName'] as String?) ?? 'Licensed Appraiser';
      final appraiserSpecialty = userData['specialization']?.toString();
      final itemCategory = (itemData['category'] ?? '').toString();
      final itemName = (itemData['name'] ?? itemData['title'] ?? 'Item').toString();

      if (!AppraisalModel.canAppraiseItem(
        appraiserSpecialty: appraiserSpecialty,
        itemCategory: itemCategory,
      )) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                AppraisalModel.getSpecialtyMismatchMessage(
                  appraiserSpecialty: appraiserSpecialty,
                  itemCategory: itemCategory,
                ),
              ),
              backgroundColor: Colors.redAccent,
            ),
          );
        }
        return;
      }

      final convoId = await createOrGetAppraisalConversation(
        appraiserId: currentUserId,
        ownerId: ownerId,
        itemId: widget.itemId,
        appraiserBusinessName: businessName,
        itemName: itemName,
      );

      if (context.mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ChatScreen(
              convoId: convoId,
              currentUserId: currentUserId,
              otherUserId: ownerId,
              otherUserName: ownerName,
              itemId: widget.itemId,
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error opening appraisal chat: $e')),
        );
      }
    }
  }

  void _openReviewDialog(BuildContext context, String ownerId, String ownerName, String itemTitle) async {
    final currentUserId = FirebaseAuth.instance.currentUser?.uid;
    if (currentUserId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please log in to submit a review.')),
      );
      return;
    }
    if (currentUserId == ownerId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You cannot review your own listing.')),
      );
      return;
    }

    final hasBorrowed = await ReviewService().hasUserBorrowedItem(
      userId: currentUserId,
      itemId: widget.itemId,
    );
    if (!hasBorrowed) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'You can only review this product after you have borrowed it.',
            ),
          ),
        );
      }
      return;
    }

    if (!context.mounted) return;
    final result = await showDialog<bool>(
      context: context,
      builder: (_) => ReviewDialog(
        revieweeId: ownerId,
        targetName: ownerName,
        itemId: widget.itemId,
        itemTitle: itemTitle,
      ),
    );
    if (result == true && mounted) {
      setState(() {});
    }
  }

  void _showLoginRequiredDialog(BuildContext context, String actionText) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.lock_outline, color: Color(0xFF98259A)),
            SizedBox(width: 8),
            Text('Login Required'),
          ],
        ),
        content: Text(
          'Visitors can browse and search items. Please log in or sign up to $actionText.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF98259A),
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const LoginPage()),
              );
            },
            child: const Text('Log In'),
          ),
        ],
      ),
    );
  }

  Future<void> _pickDates(BuildContext context) async {
    final currentUserId = FirebaseAuth.instance.currentUser?.uid ?? '';
    if (currentUserId.isEmpty) {
      _showLoginRequiredDialog(context, 'select dates and request items');
      return;
    }

    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 60)),
      initialDateRange: (_startDate != null && _endDate != null)
          ? DateTimeRange(start: _startDate!, end: _endDate!)
          : null,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(
              primary: Color(0xFF98259A),
              onPrimary: Colors.white,
              surface: Colors.white,
            ),
          ),
          child: child!,
        );
      },
    );

    if (picked != null) {
      setState(() {
        _startDate = picked.start;
        _endDate = picked.end;
      });
    }
  }

  Future<void> _handleMessageOwner(BuildContext context, String ownerId, String ownerName) async {
    final currentUserId = FirebaseAuth.instance.currentUser?.uid ?? '';
    if (currentUserId.isEmpty) {
      _showLoginRequiredDialog(context, 'message the owner and borrow this item');
      return;
    }

    // Require dates to be selected first
    if (_startDate == null || _endDate == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Row(
            children: [
              Icon(Icons.calendar_today_outlined, color: Colors.white, size: 18),
              SizedBox(width: 8),
              Text('Please select borrow dates first.'),
            ],
          ),
          backgroundColor: const Color(0xFF98259A),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      );
      return;
    }

    final priceNum = (widget.itemData['price'] as num?)?.toDouble() ?? 0.0;
    final totalDays = _endDate!.difference(_startDate!).inDays + 1;
    final totalPrice = totalDays * priceNum;
    final itemName = widget.itemData['name'] ?? widget.itemData['title'] ?? 'Item';
    final location = widget.itemData['location'] ?? widget.itemData['address'] ?? 'Location TBD';
    final pricePer = widget.itemData['pricePer'] ?? 'day';

    // Show borrow request confirmation bottom sheet
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _BorrowRequestSheet(
        itemName: itemName,
        startDate: _startDate!,
        endDate: _endDate!,
        totalDays: totalDays,
        pricePerDay: priceNum,
        totalPrice: totalPrice,
        ownerName: ownerName,
        location: location,
        pricePer: pricePer,
      ),
    );

    if (confirmed != true || !context.mounted) return;

    try {
      final convoId = await createOrGetConversation(
        currentUserId: currentUserId,
        otherUserId: ownerId,
        itemId: widget.itemId,
        startDate: _startDate!,
        endDate: _endDate!,
        totalDays: totalDays,
        totalPrice: totalPrice,
      );

      // Post a system borrow-request card as the first message
      await FirebaseFirestore.instance
          .collection('conversations')
          .doc(convoId)
          .collection('messages')
          .add({
        'senderId': currentUserId,
        'type': 'borrow_request',
        'itemName': itemName,
        'startDate': _startDate!.toIso8601String(),
        'endDate': _endDate!.toIso8601String(),
        'totalDays': totalDays,
        'totalPrice': totalPrice,
        'location': location,
        'timestamp': FieldValue.serverTimestamp(),
      });

      await FirebaseFirestore.instance
          .collection('conversations')
          .doc(convoId)
          .update({
        'lastMessageText': 'Borrow request sent for $itemName',
        'lastUpdated': FieldValue.serverTimestamp(),
      });

      if (context.mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ChatScreen(
              convoId: convoId,
              currentUserId: currentUserId,
              otherUserId: ownerId,
              otherUserName: ownerName,
              itemId: widget.itemId,
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error opening chat: $e')),
        );
      }
    }
  }


  void _openOwnerProfile(BuildContext context, String ownerId) {
    if (ownerId.isEmpty) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => UserProfilePage(userId: ownerId),
      ),
    );
  }

  Widget _buildConfidentialOwnerSection({
    required double? appraisalVal,
    required int? fnScore,
    required int? cosScore,
    required String? appraiserCondition,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFFAF5FF), Color(0xFFFBEBFB)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF98259A).withValues(alpha: 0.35), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF98259A).withValues(alpha: 0.08),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF98259A).withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.lock_person_rounded, color: Color(0xFF98259A), size: 20),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Confidential Information (Owner Only)',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF4A1A7E),
                      ),
                    ),
                    Text(
                      'Official appraisal assessment & condition scoring',
                      style: TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFF98259A),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.lock, size: 10, color: Colors.white),
                    SizedBox(width: 3),
                    Text(
                      'PRIVATE',
                      style: TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const Divider(height: 20),

          if (appraisalVal != null) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF98259A).withValues(alpha: 0.2)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Estimated Replacement Value',
                          style: TextStyle(fontSize: 11, color: Colors.grey, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '₱${appraisalVal.toStringAsFixed(0)}',
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF059669),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFF059669).withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.shield_outlined, size: 14, color: Color(0xFF059669)),
                        SizedBox(width: 4),
                        Text(
                          'Insured Value',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF059669)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          if (fnScore != null) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Row(
                  children: [
                    Icon(Icons.build_circle_outlined, size: 14, color: Color(0xFF98259A)),
                    SizedBox(width: 4),
                    Text('Function: 1-10', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                  ],
                ),
                Text(
                  '$fnScore / 10',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF98259A)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: fnScore / 10.0,
                minHeight: 8,
                backgroundColor: Colors.grey.shade200,
                valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF98259A)),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              AppraisalModel.getFunctionRubric(fnScore),
              style: TextStyle(fontSize: 10, color: Colors.grey[700], fontStyle: FontStyle.italic),
            ),
            const SizedBox(height: 10),
          ],

          if (cosScore != null) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Row(
                  children: [
                    Icon(Icons.auto_awesome, size: 14, color: Color(0xFF0284C7)),
                    SizedBox(width: 4),
                    Text('Cosmetic: 1-10', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                  ],
                ),
                Text(
                  '$cosScore / 10',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0284C7)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: cosScore / 10.0,
                minHeight: 8,
                backgroundColor: Colors.grey.shade200,
                valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF0284C7)),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              AppraisalModel.getCosmeticRubric(cosScore),
              style: TextStyle(fontSize: 10, color: Colors.grey[700], fontStyle: FontStyle.italic),
            ),
            const SizedBox(height: 10),
          ],

          if (fnScore != null && cosScore != null) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'Basis for condition: Function ($fnScore/10) + Cosmetic ($cosScore/10) → Condition: ${appraiserCondition ?? 'Certified'}',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF98259A)),
              ),
            ),
            const SizedBox(height: 10),
          ],

          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFF0FDF4),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFBBF7D0)),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.shield_outlined, size: 16, color: Color(0xFF16A34A)),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '🔒 Confidential to Owner: This estimated valuation and 1-10 rating breakdown are hidden from public borrowers. General marketplace users only see your verified condition badge.',
                    style: TextStyle(fontSize: 11, color: Color(0xFF15803D), height: 1.3),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot>(
      stream: widget.itemId.isNotEmpty
          ? FirebaseFirestore.instance.collection('items').doc(widget.itemId).snapshots()
          : null,
      builder: (context, snapshot) {
        final itemData = Map<String, dynamic>.from(widget.itemData);
        if (snapshot.hasData && snapshot.data != null && snapshot.data!.exists) {
          final liveData = snapshot.data!.data() as Map<String, dynamic>?;
          if (liveData != null) {
            itemData.addAll(liveData);
          }
        }

        final title = itemData['name'] ?? itemData['title'] ?? 'Item Details';
        final description = itemData['description'] ?? 'No description provided.';
        final category = itemData['category'] ?? 'General';
        final priceNum = (itemData['price'] as num?)?.toDouble() ?? 0.0;
        final priceStr = '₱${priceNum.toStringAsFixed(0)}';

        // Appraisal Status and Appraiser-Rated Condition (monetary appraisal value intentionally omitted)
        final rawStatus = (itemData['appraisalStatus'] as String?)?.toLowerCase();
        final isCertified = rawStatus == 'certified' || rawStatus == 'approved' || itemData['isAppraised'] == true;
        final isUnderReview = !isCertified && (rawStatus == 'in_review' || rawStatus == 'pending' || itemData['appraisalRequested'] == true);
        final isRejected = !isCertified && rawStatus == 'rejected';
        final appraiserCondition = (itemData['conditionGrade'] as String?) ??
            (itemData['appraisedCondition'] as String?);

        final ratingVal = (itemData['rating'] as num?)?.toDouble() ?? 0.0;
        final reviewCount = (itemData['reviewCount'] as num?)?.toInt() ?? 0;
        final hasReviews = ratingVal > 0 && reviewCount > 0;
        final isAvailable = itemData['isAvailable'] ?? true;
        final ownerId = itemData['ownerId'] as String? ?? '';
        final ownerName = itemData['ownerName'] ?? 'Lender';
        final currentUserId = FirebaseAuth.instance.currentUser?.uid ?? '';
        final isVisitor = currentUserId.isEmpty || FirebaseAuth.instance.currentUser == null;
        final isOwner = ownerId.isNotEmpty && ownerId == currentUserId;

        final isViewerAdmin = _currentUserProfile?['isAdmin'] == true;
        final isViewerAppraiser = _currentUserProfile?['isAppraiser'] == true ||
            _currentUserProfile?['businessVerificationStatus'] == 'approved' ||
            isViewerAdmin;
        final viewerSpecialty = _currentUserProfile?['specialization']?.toString();
        final viewerCanonicalSpecialty =
            ItemCategories.normalizeCategory(viewerSpecialty) ??
                (viewerSpecialty != null && viewerSpecialty.isNotEmpty
                    ? viewerSpecialty
                    : 'Unspecified');
        final canViewerAppraiseThisItem = isViewerAppraiser &&
            AppraisalModel.canAppraiseItem(
              appraiserSpecialty: viewerSpecialty,
              itemCategory: category.toString(),
            );

        final appraisalVal = (itemData['appraisalValue'] as num?)?.toDouble() ??
            (itemData['appraisal'] as num?)?.toDouble();
        final fnScore = itemData['functionScore'] is num ? (itemData['functionScore'] as num).toInt() : null;
        final cosScore = itemData['cosmeticScore'] is num ? (itemData['cosmeticScore'] as num).toInt() : null;

        // Image list extraction
        List<String> imageUrls = [];
        if (itemData['imageUrls'] is List && (itemData['imageUrls'] as List).isNotEmpty) {
          imageUrls = List<String>.from(itemData['imageUrls']);
        } else if (itemData['imageUrl'] is String && (itemData['imageUrl'] as String).isNotEmpty) {
          imageUrls = [itemData['imageUrl']];
        }

        final totalDays = (_startDate != null && _endDate != null)
            ? _endDate!.difference(_startDate!).inDays + 1
            : 0;
        final totalPrice = totalDays * priceNum;

        return Scaffold(
      backgroundColor: const Color(0xFFF7FAFC),
      appBar: AppBar(
        title: const Text(
          'Item Details',
          style: TextStyle(fontWeight: FontWeight.bold, color: Colors.black87),
        ),
        backgroundColor: Colors.white,
        elevation: 1,
        iconTheme: const IconThemeData(color: Colors.black87),
        actions: [
          // Report button — only for non-owner logged-in users
          if (!isOwner && !isVisitor)
            IconButton(
              icon: const Icon(Icons.flag_outlined, color: Color(0xFFE74C3C)),
              tooltip: 'Report this item',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ReportScreen(
                    targetId: widget.itemId,
                    targetType: 'item',
                    targetName: title,
                  ),
                ),
              ),
            ),
          IconButton(
            icon: const Icon(Icons.share_outlined),
            onPressed: () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Item link copied to clipboard!')),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.favorite_border),
            onPressed: () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Saved to favorites!')),
              );
            },
          ),
        ],
      ),
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [

            // Image Carousel Gallery
            Stack(
              children: [
                SizedBox(
                  height: 280,
                  width: double.infinity,
                  child: imageUrls.isNotEmpty
                      ? PageView.builder(
                          itemCount: imageUrls.length,
                          onPageChanged: (index) {
                            setState(() => _currentImageIndex = index);
                          },
                          itemBuilder: (context, index) {
                            return Image.network(
                              imageUrls[index],
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => Container(
                                color: Colors.grey[200],
                                child: const Icon(Icons.broken_image, size: 60, color: Colors.grey),
                              ),
                            );
                          },
                        )
                      : Container(
                          color: Colors.grey[200],
                          child: const Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.photo_outlined, size: 60, color: Colors.grey),
                              SizedBox(height: 8),
                              Text('No Images Provided', style: TextStyle(color: Colors.grey)),
                            ],
                          ),
                        ),
                ),

                // Availability Badge
                Positioned(
                  top: 16,
                  left: 16,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: isAvailable ? Colors.green.withValues(alpha: 0.9) : Colors.red.withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      isAvailable ? 'AVAILABLE FOR BORROW' : 'CURRENTLY BORROWED',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),

                // Page Indicator Dots
                if (imageUrls.length > 1)
                  Positioned(
                    bottom: 12,
                    right: 16,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '${_currentImageIndex + 1} / ${imageUrls.length}',
                        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
              ],
            ),

            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Confidential Information (Visible ONLY to owner, placed at the top)
                  if (isOwner && (appraisalVal != null || fnScore != null)) ...[
                    _buildConfidentialOwnerSection(
                      appraisalVal: appraisalVal,
                      fnScore: fnScore,
                      cosScore: cosScore,
                      appraiserCondition: appraiserCondition,
                    ),
                    const SizedBox(height: 16),
                  ],

                  // Title & Category Row
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                            color: Colors.black87,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFF98259A).withValues(alpha: 0.25),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          category,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF007A9B),
                          ),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 8),

                  // Rating Row & Location (Responsive Wrap to prevent overflow)
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (hasReviews) ...[
                            ...List.generate(5, (index) {
                              final starVal = index + 1;
                              if (ratingVal >= starVal) {
                                return const Icon(Icons.star, size: 18, color: Colors.amber);
                              } else if (ratingVal >= starVal - 0.5) {
                                return const Icon(Icons.star_half, size: 18, color: Colors.amber);
                              } else {
                                return Icon(Icons.star_border, size: 18, color: Colors.grey[400]);
                              }
                            }),
                            const SizedBox(width: 6),
                            Text(
                              ratingVal.toStringAsFixed(1),
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                            Text(
                              ' ($reviewCount ${reviewCount == 1 ? 'review' : 'reviews'})',
                              style: TextStyle(fontSize: 13, color: Colors.grey[600]),
                            ),
                          ] else ...[
                            ...List.generate(5, (_) => Icon(Icons.star_outline, size: 16, color: Colors.grey[400])),
                            const SizedBox(width: 6),
                            Text(
                              'No reviews yet',
                              style: TextStyle(fontSize: 13, color: Colors.grey[600], fontStyle: FontStyle.italic),
                            ),
                          ],
                        ],
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.location_on, size: 14, color: Color(0xFF98259A)),
                          const SizedBox(width: 2),
                          Text(
                            LocationHelper.formatLocationWithDistance(
                              locationData: itemData['location'],
                              distanceKm: (itemData['distanceKm'] as num?)?.toDouble(),
                            ),
                            style: TextStyle(fontSize: 12, color: Colors.grey[700]),
                          ),
                        ],
                      ),
                    ],
                  ),

                  const SizedBox(height: 16),

                  // PRICE & APPRAISAL STATUS CARD
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.05),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        // Price Section
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.sell_outlined, size: 15, color: Color(0xFF98259A)),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      'Rental Price:',
                                      style: TextStyle(fontSize: 12, color: Colors.grey[600], fontWeight: FontWeight.w500),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Flexible(
                                    child: Text(
                                      priceStr,
                                      style: const TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF98259A),
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  Text(
                                    ' / day',
                                    style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),

                        Container(width: 1, height: 48, color: Colors.grey[200]),
                        const SizedBox(width: 14),

                        // Appraisal Status Section (Displaying status & rated condition, no appraisal value)
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    isCertified
                                        ? Icons.verified
                                        : isUnderReview
                                            ? Icons.hourglass_top_rounded
                                            : isRejected
                                                ? Icons.error_outline_rounded
                                                : Icons.shield_outlined,
                                    size: 15,
                                    color: isCertified
                                        ? const Color(0xFF059669)
                                        : isUnderReview
                                            ? const Color(0xFFD97706)
                                            : isRejected
                                                ? Colors.red[700]
                                                : const Color(0xFF6B7280),
                                  ),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      'Appraisal Status:',
                                      style: TextStyle(fontSize: 12, color: Colors.grey[600], fontWeight: FontWeight.w500),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: isCertified
                                      ? const Color(0xFFECFDF5)
                                      : isUnderReview
                                          ? const Color(0xFFFFFBEB)
                                          : isRejected
                                              ? const Color(0xFFFEF2F2)
                                              : const Color(0xFFF3F4F6),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: isCertified
                                        ? const Color(0xFFA7F3D0)
                                        : isUnderReview
                                            ? const Color(0xFFFDE68A)
                                            : isRejected
                                                ? const Color(0xFFFECACA)
                                                : const Color(0xFFE5E7EB),
                                  ),
                                ),
                                child: Text(
                                  isCertified
                                      ? 'Certified Appraised'
                                      : isUnderReview
                                          ? 'Being Checked'
                                          : isRejected
                                              ? 'Appraisal Rejected'
                                              : 'Self-Reported',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: isCertified
                                        ? const Color(0xFF047857)
                                        : isUnderReview
                                            ? const Color(0xFFB45309)
                                            : isRejected
                                                ? const Color(0xFFB91C1C)
                                                : const Color(0xFF4B5563),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                isCertified
                                    ? 'Rated: ${appraiserCondition ?? 'Certified'}'
                                    : isUnderReview
                                        ? 'Review in progress'
                                        : isRejected
                                            ? 'Needs revision'
                                            : 'Awaiting Appraisal',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: Colors.grey[700],
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),

                  // APPRAISAL & CONDITION DETAILS SECTION
                  if (isCertified) ...[
                    // State 1: Officially Certified by Appraiser
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            const Color(0xFFFFFBEB),
                            Colors.amber.shade50,
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.amber.shade400, width: 1.5),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.amber.withValues(alpha: 0.15),
                            blurRadius: 8,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: const BoxDecoration(
                                  color: Colors.amber,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(Icons.verified, color: Colors.white, size: 22),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Certified Professional Appraisal',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.black87,
                                      ),
                                    ),
                                    Text(
                                      'Cert ID: ${itemData['appraisalCertificateId'] ?? 'CERT-APPRAISED'}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.amber,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: Colors.green,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Text(
                                  'VERIFIED',
                                  style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                          ),
                          const Divider(height: 20),
                          Row(
                            children: [
                              const Icon(Icons.business, size: 14, color: Color(0xFF98259A)),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  'Appraiser: ${itemData['certifiedByBusinessName'] ?? 'Licensed Professional Appraiser'}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  'Lic: ${itemData['certifiedByLicense'] ?? 'APP-REG'}',
                                  style: TextStyle(fontSize: 11, color: Colors.grey[700]),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          // Prominent Appraiser-Rated Condition Badge
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                            decoration: BoxDecoration(
                              color: Colors.amber.shade100.withValues(alpha: 0.7),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.amber.shade300),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                const Icon(Icons.stars_rounded, size: 20, color: Colors.amber),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Wrap(
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    spacing: 6,
                                    runSpacing: 4,
                                    children: [
                                      const Text(
                                        'Appraiser Rated Condition:',
                                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.black87),
                                      ),
                                      Text(
                                        appraiserCondition ?? 'Certified',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 13,
                                          color: Color(0xFF92400E),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (itemData['isSerialVerified'] == true ||
                              itemData['isCleanWorking'] == true ||
                              itemData['isOwnerMeetupVerified'] == true) ...[
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                if (itemData['isOwnerMeetupVerified'] == true)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF98259A).withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: const Color(0xFF98259A).withValues(alpha: 0.3)),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.handshake, size: 12, color: Color(0xFF98259A)),
                                        SizedBox(width: 4),
                                        Text('In-Person Meetup Verified', style: TextStyle(fontSize: 10, color: Color(0xFF98259A), fontWeight: FontWeight.bold)),
                                      ],
                                    ),
                                  ),
                                if (itemData['isSerialVerified'] == true)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Colors.green.shade50,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: Colors.green.shade200),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.check_circle, size: 12, color: Colors.green),
                                        SizedBox(width: 4),
                                        Text('Serial # Verified', style: TextStyle(fontSize: 10, color: Colors.green, fontWeight: FontWeight.bold)),
                                      ],
                                    ),
                                  ),
                                if (itemData['isCleanWorking'] == true)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Colors.green.shade50,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: Colors.green.shade200),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.check_circle, size: 12, color: Colors.green),
                                        SizedBox(width: 4),
                                        Text('Clean & Fully Functional', style: TextStyle(fontSize: 10, color: Colors.green, fontWeight: FontWeight.bold)),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ],

                          // Documented Defects Section
                          const SizedBox(height: 12),
                          const Divider(height: 1),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Icon(
                                (itemData['documentedDefects'] is List && (itemData['documentedDefects'] as List).isNotEmpty)
                                    ? Icons.report_problem_outlined
                                    : Icons.verified_outlined,
                                size: 16,
                                color: (itemData['documentedDefects'] is List && (itemData['documentedDefects'] as List).isNotEmpty)
                                    ? const Color(0xFFD97706)
                                    : const Color(0xFF059669),
                              ),
                              const SizedBox(width: 6),
                              const Text(
                                'Documented Defects Tracking:',
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.black87),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          if (itemData['documentedDefects'] is List && (itemData['documentedDefects'] as List).isNotEmpty) ...[
                            Column(
                              children: (itemData['documentedDefects'] as List).map<Widget>((d) {
                                final map = Map<String, dynamic>.from(d as Map);
                                final severity = map['severity'] ?? 'Minor';
                                final category = map['category'] ?? 'Defect';
                                final desc = map['description'] ?? '';
                                final photoUrl = map['photoUrl'] as String?;
                                final sevColor = DocumentedDefect.getSeverityColor(severity);

                                return Container(
                                  margin: const EdgeInsets.only(bottom: 6),
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: Colors.amber.shade200),
                                  ),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      if (photoUrl != null && photoUrl.isNotEmpty) ...[
                                        ClipRRect(
                                          borderRadius: BorderRadius.circular(6),
                                          child: Image.network(
                                            photoUrl,
                                            width: 38,
                                            height: 38,
                                            fit: BoxFit.cover,
                                            errorBuilder: (_, _, _) => Container(width: 38, height: 38, color: Colors.grey[200]),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                      ],
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                                  decoration: BoxDecoration(
                                                    color: sevColor,
                                                    borderRadius: BorderRadius.circular(4),
                                                  ),
                                                  child: Text(
                                                    severity.toString().toUpperCase(),
                                                    style: const TextStyle(color: Colors.white, fontSize: 8, fontWeight: FontWeight.bold),
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Text(
                                                  category,
                                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              desc,
                                              style: TextStyle(fontSize: 11, color: Colors.grey[800]),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }).toList(),
                            ),
                          ] else ...[
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF0FDF4),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: const Color(0xFFBBF7D0)),
                              ),
                              child: const Row(
                                children: [
                                  Icon(Icons.check_circle, size: 14, color: Color(0xFF16A34A)),
                                  SizedBox(width: 6),
                                  Text(
                                    'Zero Pre-Existing Defects Found During Inspection',
                                    style: TextStyle(fontSize: 11, color: Color(0xFF15803D), fontWeight: FontWeight.bold),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          if (itemData['appraiserNotes'] != null &&
                              (itemData['appraiserNotes'] as String).isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              '"${itemData['appraiserNotes']}"',
                              style: TextStyle(fontSize: 11, fontStyle: FontStyle.italic, color: Colors.grey[800]),
                            ),
                          ],
                        ],
                      ),
                    ),

                    // Appraiser action button for certified item
                    if (!isOwner && (isViewerAppraiser || isViewerAdmin)) ...[
                      const SizedBox(height: 10),
                      if (canViewerAppraiseThisItem)
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () => _messageOwnerToAppraise(context, itemData, ownerId, ownerName),
                                icon: const Icon(Icons.chat_bubble_outline, size: 16, color: Color(0xFF98259A)),
                                label: const Text('Appraisal Chat', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF98259A))),
                                style: OutlinedButton.styleFrom(
                                  side: const BorderSide(color: Color(0xFF98259A)),
                                  padding: const EdgeInsets.symmetric(vertical: 10),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ElevatedButton.icon(
                                onPressed: () => _openAppraisalDialog(context, itemData),
                                icon: const Icon(Icons.edit_note, color: Colors.white, size: 16),
                                label: const Text(
                                  'Re-Appraise',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.white),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF98259A),
                                  padding: const EdgeInsets.symmetric(vertical: 10),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                              ),
                            ),
                          ],
                        )
                      else
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            onPressed: null,
                            icon: const Icon(Icons.lock_outline, size: 16),
                            label: Text(
                              'Specialty Restricted ($viewerCanonicalSpecialty Only)',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                            ),
                            style: ElevatedButton.styleFrom(
                              disabledBackgroundColor: Colors.grey.shade200,
                              disabledForegroundColor: Colors.grey.shade700,
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                        ),
                    ],
                  ] else if (isUnderReview) ...[
                    // State 2: Currently Being Checked by Appraiser
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFDF5),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.amber.shade300, width: 1.5),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.amber.withValues(alpha: 0.1),
                            blurRadius: 8,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: Colors.amber.shade100,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(Icons.manage_search_rounded, color: Color(0xFFD97706), size: 22),
                              ),
                              const SizedBox(width: 10),
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Being Checked by Appraiser',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.black87,
                                      ),
                                    ),
                                    Text(
                                      'Professional inspection in progress',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFFD97706),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFEF3C7),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: const Color(0xFFFCD34D)),
                                ),
                                child: const Text(
                                  'UNDER REVIEW',
                                  style: TextStyle(
                                    color: Color(0xFF92400E),
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const Divider(height: 20),
                          Text(
                            'An accredited Orchid appraiser is currently inspecting this item to verify its specifications and rate its physical condition.',
                            style: TextStyle(fontSize: 12, color: Colors.grey[700], height: 1.3),
                          ),
                          const SizedBox(height: 10),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: Colors.amber.shade50,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.amber.shade200),
                            ),
                            child: const Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Icon(Icons.hourglass_top_rounded, size: 16, color: Color(0xFFD97706)),
                                SizedBox(width: 6),
                                Expanded(
                                  child: Wrap(
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    spacing: 6,
                                    runSpacing: 4,
                                    children: [
                                      Text(
                                        'Appraiser Rated Condition:',
                                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.black87),
                                      ),
                                      Text(
                                        'Assessment in Progress',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12,
                                          color: Color(0xFFB45309),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 6),
                          const Row(
                            children: [
                              Icon(Icons.verified_outlined, size: 13, color: Color(0xFFD97706)),
                              SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  'Official condition will be rated by the appraiser upon review.',
                                  style: TextStyle(fontSize: 11, color: Colors.grey),
                                ),
                              ),
                            ],
                          ),
                          if (isOwner) ...[
                            const SizedBox(height: 10),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: const Color(0xFF98259A).withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Row(
                                children: [
                                  Icon(Icons.check_circle_outline, size: 16, color: Color(0xFF98259A)),
                                  SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Your appraisal request is queued. An appraiser will rate your item shortly.',
                                      style: TextStyle(fontSize: 11, color: Color(0xFF98259A), fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          if (!isOwner && (isViewerAppraiser || isViewerAdmin)) ...[
                            const SizedBox(height: 10),
                            SizedBox(
                              width: double.infinity,
                              child: ElevatedButton.icon(
                                onPressed: canViewerAppraiseThisItem
                                    ? () => _messageOwnerToAppraise(context, itemData, ownerId, ownerName)
                                    : null,
                                icon: Icon(
                                  canViewerAppraiseThisItem ? Icons.handshake_outlined : Icons.lock_outline,
                                  color: canViewerAppraiseThisItem ? Colors.white : Colors.grey.shade700,
                                  size: 18,
                                ),
                                label: Text(
                                  canViewerAppraiseThisItem
                                      ? 'Coordinate Meetup & Appraise'
                                      : 'Specialty Restricted ($viewerCanonicalSpecialty Only)',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: canViewerAppraiseThisItem ? Colors.white : Colors.grey.shade700,
                                  ),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF98259A),
                                  disabledBackgroundColor: Colors.grey.shade200,
                                  disabledForegroundColor: Colors.grey.shade700,
                                  padding: const EdgeInsets.symmetric(vertical: 10),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ] else ...[
                    // State 3: Standard Listing (Not Appraised / Self-Reported)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFBEBFB),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFF98259A).withValues(alpha: 0.3)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.stars_rounded, color: Color(0xFF98259A), size: 24),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      spacing: 6,
                                      runSpacing: 4,
                                      children: [
                                        const Text(
                                          'Item Condition:',
                                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF98259A),
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            appraiserCondition ?? (itemData['condition'] as String?) ?? 'Pending Appraisal',
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 11,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Official condition is evaluated and certified by an accredited appraiser.',
                                      style: TextStyle(fontSize: 11, color: Colors.grey[700]),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          if (isOwner) ...[
                            const SizedBox(height: 10),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: () async {
                                  if (widget.itemId.isNotEmpty) {
                                    await FirebaseFirestore.instance
                                        .collection('items')
                                        .doc(widget.itemId)
                                        .update({
                                          'appraisalRequested': true,
                                          'appraisalStatus': 'pending',
                                        });
                                  }
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text('Appraisal requested! Professional appraisers will review your item.'),
                                        backgroundColor: Color(0xFF98259A),
                                      ),
                                    );
                                    setState(() {
                                      widget.itemData['appraisalRequested'] = true;
                                      widget.itemData['appraisalStatus'] = 'pending';
                                    });
                                  }
                                },
                                icon: const Icon(Icons.verified_outlined, size: 16),
                                label: const Text(
                                  'Request Official Professional Appraisal',
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                                ),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFF98259A),
                                  side: const BorderSide(color: Color(0xFF98259A)),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                              ),
                            ),
                          ],
                          if (!isOwner && (isViewerAppraiser || isViewerAdmin)) ...[
                            const SizedBox(height: 10),
                            SizedBox(
                              width: double.infinity,
                              child: ElevatedButton.icon(
                                onPressed: canViewerAppraiseThisItem
                                    ? () => _messageOwnerToAppraise(context, itemData, ownerId, ownerName)
                                    : null,
                                icon: Icon(
                                  canViewerAppraiseThisItem ? Icons.handshake_outlined : Icons.lock_outline,
                                  color: canViewerAppraiseThisItem ? Colors.white : Colors.grey.shade700,
                                  size: 18,
                                ),
                                label: Text(
                                  canViewerAppraiseThisItem
                                      ? 'Coordinate Meetup & Appraise'
                                      : 'Specialty Restricted ($viewerCanonicalSpecialty Only)',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: canViewerAppraiseThisItem ? Colors.white : Colors.grey.shade700,
                                  ),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF98259A),
                                  disabledBackgroundColor: Colors.grey.shade200,
                                  disabledForegroundColor: Colors.grey.shade700,
                                  padding: const EdgeInsets.symmetric(vertical: 10),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 16),

                  // DESCRIPTION SECTION
                  const Row(
                    children: [
                      Icon(Icons.notes_rounded, color: Color(0xFF98259A), size: 20),
                      SizedBox(width: 6),
                      Text(
                        'Description',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.grey.shade200),
                    ),
                    child: Text(
                      description,
                      style: const TextStyle(
                        fontSize: 15,
                        color: Colors.black87,
                        height: 1.4,
                      ),
                    ),
                  ),

                  const SizedBox(height: 20),

                  // Owner Information Card (Tapping opens Lender Profile!)
                  StreamBuilder<DocumentSnapshot>(
                    stream: ownerId.isNotEmpty
                        ? FirebaseFirestore.instance.collection('users').doc(ownerId).snapshots()
                        : null,
                    builder: (context, snapshot) {
                      String? photoUrl;
                      double? ownerRating;
                      int ownerReviews = 0;
                      if (snapshot.hasData && snapshot.data!.exists) {
                        final uData = snapshot.data!.data() as Map<String, dynamic>?;
                        photoUrl = uData?['photoURL'] ?? uData?['profilePictureUrl'];
                        ownerRating = (uData?['rating'] as num?)?.toDouble();
                        ownerReviews = (uData?['reviewCount'] as num?)?.toInt() ?? 0;
                      }

                      return InkWell(
                        onTap: () => _openOwnerProfile(context, ownerId),
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: Colors.grey.shade200),
                          ),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 22,
                                backgroundColor: const Color(0xFFFBEBFB),
                                backgroundImage: isValidImageUrl(photoUrl)
                                    ? NetworkImage(photoUrl!)
                                    : null,
                                child: !isValidImageUrl(photoUrl)
                                    ? const Icon(Icons.person, color: Color(0xFF98259A))
                                    : null,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            ownerName,
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        const Icon(Icons.arrow_forward_ios, size: 12, color: Colors.grey),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Row(
                                      children: [
                                        if (ownerReviews > 0 && ownerRating != null && ownerRating > 0) ...[
                                          const Icon(Icons.star, size: 13, color: Colors.amber),
                                          const SizedBox(width: 2),
                                          Text(
                                            '${ownerRating.toStringAsFixed(1)} ($ownerReviews) • ',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.bold,
                                              color: Colors.black87,
                                            ),
                                          ),
                                        ],
                                        const Icon(Icons.verified, size: 12, color: Colors.blue),
                                        const SizedBox(width: 4),
                                        Text(
                                          'Lender Profile',
                                          style: TextStyle(fontSize: 11, color: Colors.grey[600]),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),

                  const SizedBox(height: 24),

                  // BORROW DATE PICKER & ACTION
                  if (!isOwner) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Select Borrow Duration',
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                        ),
                        if (_startDate != null && _endDate != null)
                          TextButton.icon(
                            onPressed: () {
                              setState(() {
                                _startDate = null;
                                _endDate = null;
                              });
                            },
                            icon: const Icon(Icons.close, size: 16, color: Color(0xFF98259A)),
                            label: const Text(
                              'Clear Date',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF98259A),
                              ),
                            ),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    InkWell(
                      onTap: () => _pickDates(context),
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: (_startDate != null && _endDate != null)
                                ? const Color(0xFF98259A)
                                : Colors.grey.shade300,
                            width: (_startDate != null && _endDate != null) ? 1.5 : 1,
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.calendar_month, color: Color(0xFF98259A)),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _startDate != null && _endDate != null
                                        ? '${DateFormat('MMM d, yyyy').format(_startDate!)} — ${DateFormat('MMM d, yyyy').format(_endDate!)}'
                                        : 'Select Borrow Dates',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 14,
                                      color: _startDate != null ? Colors.black87 : Colors.grey[700],
                                    ),
                                  ),
                                  if (totalDays > 0)
                                    Text(
                                      '$totalDays day(s) × $priceStr = ₱${totalPrice.toStringAsFixed(0)} total',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Color(0xFF98259A),
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (_startDate != null && _endDate != null)
                              Tooltip(
                                message: 'Clear selected dates',
                                child: InkWell(
                                  onTap: () {
                                    setState(() {
                                      _startDate = null;
                                      _endDate = null;
                                    });
                                  },
                                  borderRadius: BorderRadius.circular(16),
                                  child: const Padding(
                                    padding: EdgeInsets.all(4.0),
                                    child: Icon(Icons.cancel_rounded, color: Colors.grey, size: 20),
                                  ),
                                ),
                              )
                            else
                              const Icon(Icons.arrow_forward_ios, size: 14, color: Colors.grey),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 16),

                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: () => _handleMessageOwner(context, ownerId, ownerName),
                        icon: Icon(isVisitor ? Icons.login : Icons.message_rounded),
                        label: Text(
                          isVisitor
                              ? 'Log In to Borrow'
                              : (_startDate != null && _endDate != null
                                  ? 'Request to Borrow (₱${totalPrice.toStringAsFixed(0)})'
                                  : 'Message Owner'),
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF98259A),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          elevation: 2,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 24),
                  const Divider(),
                  const SizedBox(height: 16),

                  // RATINGS & REVIEWS SECTION
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'Ratings & Reviews',
                            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                          ),
                          if (reviewCount > 0) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFF98259A).withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                '$reviewCount',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF98259A),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (!isOwner)
                        StreamBuilder<bool>(
                          stream: _hasBorrowedItemStream,
                          initialData: false,
                          builder: (context, borrowSnap) {
                            final canReview = borrowSnap.data == true;
                            if (canReview) {
                              return ElevatedButton.icon(
                                onPressed: () => _openReviewDialog(context, ownerId, ownerName, title),
                                icon: const Icon(Icons.rate_review_outlined, size: 16),
                                label: const Text('Write Review', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF98259A),
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  elevation: 0,
                                ),
                              );
                            }
                            return InkWell(
                              onTap: () {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'You can only review this product after you have borrowed it.',
                                    ),
                                  ),
                                );
                              },
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                decoration: BoxDecoration(
                                  color: Colors.grey.shade200,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.lock_outline, size: 14, color: Colors.grey.shade700),
                                    const SizedBox(width: 5),
                                    Text(
                                      'Borrow to Review',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.grey.shade700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // Rating Summary Card
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.grey.shade200),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.03),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Text(
                              hasReviews ? ratingVal.toStringAsFixed(1) : '—',
                              style: const TextStyle(
                                fontSize: 36,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF2D3748),
                                height: 1.1,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: List.generate(5, (index) {
                                final starVal = index + 1;
                                if (ratingVal >= starVal) {
                                  return const Icon(Icons.star, size: 16, color: Colors.amber);
                                } else if (ratingVal >= starVal - 0.5) {
                                  return const Icon(Icons.star_half, size: 16, color: Colors.amber);
                                } else {
                                  return Icon(Icons.star_border, size: 16, color: Colors.grey[400]);
                                }
                              }),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              hasReviews
                                  ? '$reviewCount ${reviewCount == 1 ? 'review' : 'reviews'}'
                                  : 'No reviews yet',
                              style: TextStyle(fontSize: 11, color: Colors.grey[600]),
                            ),
                          ],
                        ),
                        const SizedBox(width: 20),
                        Container(height: 60, width: 1, color: Colors.grey.shade200),
                        const SizedBox(width: 20),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                hasReviews ? 'Verified borrower ratings' : 'Be the first to review!',
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.black87),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                hasReviews
                                    ? 'Reviews are submitted by verified borrowers and update real-time.'
                                    : 'Borrowed this item? Share your feedback to help future borrowers.',
                                style: TextStyle(fontSize: 12, color: Colors.grey[600], height: 1.3),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Reviews List Stream
                  StreamBuilder<QuerySnapshot>(
                    stream: ReviewService().getItemReviewsStream(widget.itemId),
                    builder: (context, revSnapshot) {
                      if (revSnapshot.connectionState == ConnectionState.waiting) {
                        return const Center(
                          child: Padding(
                            padding: EdgeInsets.all(16),
                            child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF98259A)),
                          ),
                        );
                      }

                      final docs = revSnapshot.data?.docs ?? [];
                      if (docs.isEmpty) {
                        return Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: Colors.grey.shade200),
                          ),
                          child: Column(
                            children: [
                              Icon(Icons.rate_review_outlined, size: 36, color: Colors.grey[400]),
                              const SizedBox(height: 8),
                              Text(
                                'No reviews yet for this item',
                                style: TextStyle(fontWeight: FontWeight.w600, color: Colors.grey[700]),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                !isOwner
                                    ? 'Have you borrowed this? Click "Write Review" above!'
                                    : 'Borrowers will be able to review this item after borrowing.',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 12, color: Colors.grey[500]),
                              ),
                            ],
                          ),
                        );
                      }

                      return Column(
                        children: docs.map((doc) {
                          final rev = doc.data() as Map<String, dynamic>;
                          final revRating = (rev['rating'] as num?)?.toDouble() ?? 5.0;
                          final reviewerName = rev['reviewerName'] ?? 'Verified Borrower';
                          final reviewerPhoto = rev['reviewerPhoto'] as String?;
                          final comment = rev['comment'] ?? '';
                          final reviewerId = rev['reviewerId'] ?? '';
                          final reviewId = doc.id;
                          DateTime? createdAt;
                          if (rev['createdAt'] is Timestamp) {
                            createdAt = (rev['createdAt'] as Timestamp).toDate();
                          }

                          final canDelete = reviewerId.isNotEmpty &&
                              (reviewerId == currentUserId || isViewerAdmin);

                          return Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: Colors.grey.shade200),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.02),
                                  blurRadius: 6,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    CircleAvatar(
                                      radius: 18,
                                      backgroundColor: const Color(0xFF98259A).withValues(alpha: 0.1),
                                      backgroundImage: (reviewerPhoto != null && reviewerPhoto.isNotEmpty)
                                          ? NetworkImage(reviewerPhoto)
                                          : null,
                                      child: (reviewerPhoto == null || reviewerPhoto.isEmpty)
                                          ? Text(
                                              reviewerName.isNotEmpty ? reviewerName[0].toUpperCase() : '?',
                                              style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF98259A)),
                                            )
                                          : null,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            reviewerName,
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                          ),
                                          if (createdAt != null)
                                            Text(
                                              DateFormat('MMM d, yyyy').format(createdAt),
                                              style: TextStyle(fontSize: 11, color: Colors.grey[500]),
                                            ),
                                        ],
                                      ),
                                    ),
                                    Row(
                                      children: List.generate(5, (sIdx) {
                                        return Icon(
                                          sIdx < revRating ? Icons.star : Icons.star_border,
                                          size: 14,
                                          color: Colors.amber[700],
                                        );
                                      }),
                                    ),
                                    if (canDelete) ...[
                                      const SizedBox(width: 4),
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline, size: 18, color: Colors.redAccent),
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(),
                                        tooltip: 'Delete review',
                                        onPressed: () async {
                                          final confirm = await showDialog<bool>(
                                            context: context,
                                            builder: (ctx) => AlertDialog(
                                              title: const Text('Delete Review?'),
                                              content: const Text('Are you sure you want to remove your review? The item rating will automatically update.'),
                                              actions: [
                                                TextButton(
                                                  onPressed: () => Navigator.pop(ctx, false),
                                                  child: const Text('Cancel'),
                                                ),
                                                TextButton(
                                                  onPressed: () => Navigator.pop(ctx, true),
                                                  style: TextButton.styleFrom(foregroundColor: Colors.red),
                                                  child: const Text('Delete'),
                                                ),
                                              ],
                                            ),
                                          );
                                          if (confirm == true) {
                                            await ReviewService().deleteReview(
                                              reviewId: reviewId,
                                              itemId: widget.itemId,
                                              revieweeId: ownerId,
                                            );
                                            if (context.mounted) {
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                const SnackBar(content: Text('Review deleted and rating updated.')),
                                              );
                                            }
                                          }
                                        },
                                      ),
                                    ],
                                  ],
                                ),
                                if (comment.isNotEmpty) ...[
                                  const SizedBox(height: 10),
                                  Text(
                                    comment,
                                    style: const TextStyle(fontSize: 13, color: Colors.black87, height: 1.35),
                                  ),
                                ],
                              ],
                            ),
                          );
                        }).toList(),
                      );
                    },
                  ),

                  const SizedBox(height: 24),
                  const Divider(),
                  const SizedBox(height: 12),

                  // SIMILAR ITEMS IN THIS CATEGORY
                  const Text(
                    'Similar items in this category',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),

                  FutureBuilder<QuerySnapshot>(
                    future: FirebaseFirestore.instance
                        .collection('items')
                        .where('category', isEqualTo: itemData['category'])
                        .where(FieldPath.documentId, isNotEqualTo: widget.itemId)
                        .limit(4)
                        .get(),
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const Center(
                          child: Padding(
                            padding: EdgeInsets.all(20),
                            child: CircularProgressIndicator(color: Color(0xFF98259A)),
                          ),
                        );
                      }

                      final items = snapshot.data?.docs ?? [];
                      if (items.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            'No other items currently listed under $category.',
                            style: TextStyle(color: Colors.grey[600]),
                          ),
                        );
                      }

                      return Column(
                        children: items.map((doc) {
                          final data = doc.data() as Map<String, dynamic>;
                          final itemTitle = data['name'] ?? data['title'] ?? 'Unnamed Item';
                          final itemDesc = data['description'] ?? '';
                          final itemPrice = '₱${data['price'] ?? 0}/day';

                          List<String> imgs = [];
                          if (data['imageUrls'] is List && (data['imageUrls'] as List).isNotEmpty) {
                            imgs = List<String>.from(data['imageUrls']);
                          } else if (data['imageUrl'] is String && (data['imageUrl'] as String).isNotEmpty) {
                            imgs = [data['imageUrl']];
                          }

                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            elevation: 1,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: ListTile(
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                              leading: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: imgs.isNotEmpty
                                    ? Image.network(
                                        imgs[0],
                                        width: 54,
                                        height: 54,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, _, _) => Container(
                                          width: 54,
                                          height: 54,
                                          color: Colors.grey[200],
                                          child: const Icon(Icons.image_not_supported, size: 24),
                                        ),
                                      )
                                    : Container(
                                        width: 54,
                                        height: 54,
                                        color: Colors.grey[200],
                                        child: const Icon(Icons.image_not_supported, size: 24),
                                      ),
                              ),
                              title: Text(
                                itemTitle,
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                              ),
                              subtitle: Text(
                                itemDesc,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                              ),
                              trailing: Text(
                                itemPrice,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF98259A),
                                  fontSize: 13,
                                ),
                              ),
                              onTap: () {
                                Navigator.pushReplacement(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => ItemDetailScreen(itemData: data, itemId: doc.id),
                                  ),
                                );
                              },
                            ),
                          );
                        }).toList(),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
        );
      },
    );
  }
}

// ── Borrow Request Confirmation Bottom Sheet ──────────────────────────────────

class _BorrowRequestSheet extends StatelessWidget {
  final String itemName;
  final DateTime startDate;
  final DateTime endDate;
  final int totalDays;
  final double pricePerDay;
  final double totalPrice;
  final String ownerName;
  final String location;
  final String pricePer;

  const _BorrowRequestSheet({
    required this.itemName,
    required this.startDate,
    required this.endDate,
    required this.totalDays,
    required this.pricePerDay,
    required this.totalPrice,
    required this.ownerName,
    required this.location,
    required this.pricePer,
  });

  @override
  Widget build(BuildContext context) {
    String fmt(DateTime d) =>
        '${_monthName(d.month)} ${d.day}, ${d.year}';

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        left: 24,
        right: 24,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Handle bar
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey[300],
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          const SizedBox(height: 20),

          // Title
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF98259A).withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.handshake_outlined,
                    color: Color(0xFF98259A), size: 24),
              ),
              const SizedBox(width: 14),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Borrow Request',
                      style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF1A1A2E))),
                  Text('Send to $ownerName',
                      style: const TextStyle(
                          fontSize: 12, color: Colors.black45)),
                ],
              ),
            ],
          ),

          const SizedBox(height: 20),
          const Divider(),
          const SizedBox(height: 16),

          // Request details card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFFF7FAFC),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              children: [
                _DetailRow(
                  icon: Icons.inventory_2_outlined,
                  label: 'Item',
                  value: itemName,
                  bold: true,
                ),
                const SizedBox(height: 12),
                _DetailRow(
                  icon: Icons.calendar_today_outlined,
                  label: 'Start Date',
                  value: fmt(startDate),
                ),
                const SizedBox(height: 12),
                _DetailRow(
                  icon: Icons.event_outlined,
                  label: 'End Date',
                  value: fmt(endDate),
                ),
                const SizedBox(height: 12),
                _DetailRow(
                  icon: Icons.timelapse,
                  label: 'Duration',
                  value: '$totalDays day${totalDays > 1 ? 's' : ''}',
                ),
                const SizedBox(height: 12),
                _DetailRow(
                  icon: Icons.location_on_outlined,
                  label: 'Location',
                  value: location,
                ),
                const SizedBox(height: 12),
                const Divider(),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '₱${pricePerDay.toStringAsFixed(0)} × $totalDays $pricePer${totalDays > 1 ? 's' : ''}',
                      style: const TextStyle(
                          fontSize: 13, color: Colors.black54),
                    ),
                    Text(
                      '₱${totalPrice.toStringAsFixed(0)}',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF98259A),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF3E0),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Row(
              children: [
                Icon(Icons.info_outline, size: 16, color: Color(0xFFE67E22)),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Your request will be sent to the lender. They may accept or deny it in the chat.',
                    style: TextStyle(
                        fontSize: 11, color: Color(0xFFE67E22)),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // Buttons
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(context, false),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    side: const BorderSide(color: Colors.grey),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('Cancel',
                      style: TextStyle(
                          color: Colors.grey, fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: ElevatedButton.icon(
                  onPressed: () => Navigator.pop(context, true),
                  icon: const Icon(Icons.send_rounded,
                      size: 18, color: Colors.white),
                  label: const Text(
                    'Send Request',
                    style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 15),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF98259A),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _monthName(int m) => const [
        '', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
        'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
      ][m];
}

class _DetailRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final bool bold;

  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
    this.bold = false,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 16, color: const Color(0xFF98259A)),
        const SizedBox(width: 10),
        Text('$label  ',
            style:
                const TextStyle(fontSize: 12, color: Colors.black45)),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: bold ? FontWeight.bold : FontWeight.w500,
              color: const Color(0xFF1A1A2E),
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
