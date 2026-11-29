import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:lendly/core/constants/item_categories.dart';
import 'package:lendly/features/appraisal/presentation/widgets/appraisal_form_dialog.dart';
import 'package:lendly/features/appraisal/domain/models/appraisal_model.dart';
import 'package:lendly/features/items/presentation/pages/item_detail_screen.dart';
import 'package:lendly/features/business/data/repositories/business_application_repository.dart';
import 'package:lendly/features/business/presentation/pages/register_business_screen.dart';
import 'package:lendly/core/utils/convo_utils.dart';
import 'package:lendly/features/chat/presentation/pages/chat_screen.dart';

class AppraisalDashboard extends StatefulWidget {
  const AppraisalDashboard({super.key});

  @override
  State<AppraisalDashboard> createState() => _AppraisalDashboardState();
}

class _AppraisalDashboardState extends State<AppraisalDashboard> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final TextEditingController _searchController = TextEditingController();
  late final String _uid;
  Future<DocumentSnapshot>? _userProfileFuture;
  late final Stream<QuerySnapshot> _itemsStream;
  Stream<QuerySnapshot>? _certifiedItemsStream;
  String _searchQuery = '';
  String _selectedCategory = 'All';
  String _filterType = 'all'; // 'all', 'my_specialty', 'needs_appraisal', 'requested', 'certified'

  final List<String> _categories = ItemCategories.filterCategories;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    if (_uid.isNotEmpty) {
      _userProfileFuture =
          FirebaseFirestore.instance.collection('users').doc(_uid).get();
      _certifiedItemsStream = FirebaseFirestore.instance
          .collection('items')
          .where('certifiedByAppraiserId', isEqualTo: _uid)
          .snapshots();
    }
    _itemsStream = FirebaseFirestore.instance.collection('items').snapshots();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _openAppraisalModal(
    BuildContext context,
    Map<String, dynamic> itemData,
    String itemId, {
    String? appraiserSpecialty,
  }) async {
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
        itemId: itemId,
        isMeetupPreVerified: itemData['isOwnerMeetupVerified'] == true,
      ),
    );
    if (result == true) {
      setState(() {});
    }
  }

  Future<void> _startAppraisalFlow(
    BuildContext context,
    Map<String, dynamic> itemData,
    String itemId, {
    String? appraiserSpecialty,
  }) async {
    final currentUserId = FirebaseAuth.instance.currentUser?.uid ?? '';
    final ownerId = (itemData['ownerId'] ?? '').toString();
    final ownerName = (itemData['ownerName'] ?? 'Owner').toString();
    final itemName = (itemData['name'] ?? itemData['title'] ?? 'Item').toString();
    final itemCategory = (itemData['category'] ?? '').toString();

    if (currentUserId.isEmpty || ownerId.isEmpty) return;
    if (currentUserId == ownerId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Self-Appraisal Prohibited: You cannot appraise your own item listing.')),
      );
      return;
    }

    try {
      // Fetch appraiser's verified business name & specialty
      final userDoc = await FirebaseFirestore.instance.collection('users').doc(currentUserId).get();
      final userData = userDoc.data() ?? {};
      final businessName = (userData['businessName'] as String?) ?? 'Licensed Appraiser';
      final effectiveSpecialty = appraiserSpecialty ?? (userData['specialization'] as String?);

      if (!AppraisalModel.canAppraiseItem(
        appraiserSpecialty: effectiveSpecialty,
        itemCategory: itemCategory,
      )) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                AppraisalModel.getSpecialtyMismatchMessage(
                  appraiserSpecialty: effectiveSpecialty,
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
        itemId: itemId,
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
              itemId: itemId,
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

  @override
  Widget build(BuildContext context) {
    final uid = _uid;

    return Scaffold(
      backgroundColor: const Color(0xFFF7FAFC),
      appBar: AppBar(
        title: const Text(
          'Professional Appraisal Portal',
          style: TextStyle(fontWeight: FontWeight.bold, color: Colors.black87),
        ),
        backgroundColor: Colors.white,
        elevation: 1,
        iconTheme: const IconThemeData(color: Colors.black87),
      ),
      body: FutureBuilder<DocumentSnapshot>(
        future: _userProfileFuture,
        builder: (context, userSnapshot) {
          if (userSnapshot.connectionState == ConnectionState.waiting &&
              !userSnapshot.hasData) {
            return const Center(
              child: CircularProgressIndicator(color: Color(0xFF98259A)),
            );
          }

          final userData = (userSnapshot.data?.data() as Map<String, dynamic>?) ?? {};
          final isVerifiedAppraiser = userData['isAppraiser'] == true &&
              userData['businessVerificationStatus'] == 'approved';

          if (!isVerifiedAppraiser) {
            final isVerifiedUser = BusinessApplicationRepository.canUserApplyAsAppraiser(userData);
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: const Color(0xFF98259A).withValues(alpha: 0.1),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.lock_outline_rounded,
                        size: 64,
                        color: Color(0xFF98259A),
                      ),
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      'Appraiser Dashboard Restricted',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Colors.black87,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      isVerifiedUser
                          ? 'The Appraiser Dashboard is only visible to users who applied and are verified as an appraiser by the administrator.'
                          : 'You must become a verified user first before applying to become an appraiser.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 14, color: Colors.black54, height: 1.4),
                    ),
                    const SizedBox(height: 24),
                    ElevatedButton.icon(
                      onPressed: isVerifiedUser
                          ? () {
                              Navigator.pushReplacement(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => RegisterBusinessScreen(existingData: userData),
                                ),
                              );
                            }
                          : null,
                      icon: Icon(
                        isVerifiedUser ? Icons.assignment_turned_in : Icons.verified_user_outlined,
                        color: Colors.white,
                        size: 18,
                      ),
                      label: Text(
                        isVerifiedUser
                            ? 'Apply as an Appraiser'
                            : 'Verify Identity on Profile First',
                        style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF98259A),
                        disabledBackgroundColor: Colors.grey[400],
                        disabledForegroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          final businessName = userData['businessName'] is String && (userData['businessName'] as String).isNotEmpty
              ? userData['businessName']
              : 'Certified Valuation Agency';
          final licenseNo = userData['licenseNumber'] is String && (userData['licenseNumber'] as String).isNotEmpty
              ? userData['licenseNumber']
              : 'APP-2026-VERIFIED';
          final rawSpec = userData['specialization']?.toString();
          final specialization = ItemCategories.normalizeCategory(rawSpec) ??
              (rawSpec != null && rawSpec.isNotEmpty ? rawSpec : ItemCategories.defaultCategory);

          return Column(
            children: [
              // Top Header Banner
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Color(0xFF4A1A7E), Color(0xFF98259A)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.2),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.verified_outlined, color: Colors.amber, size: 28),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                businessName,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 19,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Row(
                                children: [
                                  const Icon(Icons.shield, color: Colors.greenAccent, size: 14),
                                  const SizedBox(width: 4),
                                  Text(
                                    'License #: $licenseNo',
                                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.amber,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Text(
                            'PRO APPRAISER',
                            style: TextStyle(
                              color: Colors.black,
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _buildHeaderStat('SPECIALTY', specialization),
                        Container(width: 1, height: 26, color: Colors.white24),
                        _buildHeaderStat('STATUS', 'VERIFIED'),
                        Container(width: 1, height: 26, color: Colors.white24),
                        _buildHeaderStat('RATING SYSTEM', 'Function & Cosmetic (1-10)'),
                      ],
                    ),
                  ],
                ),
              ),

              // Search Bar & Filter Controls
              Container(
                color: Colors.white,
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
                child: Column(
                  children: [
                    TextField(
                      controller: _searchController,
                      onChanged: (val) => setState(() => _searchQuery = val.toLowerCase()),
                      decoration: InputDecoration(
                        hintText: 'Search items, owners, or keywords to appraise...',
                        prefixIcon: const Icon(Icons.search, color: Color(0xFF98259A)),
                        filled: true,
                        fillColor: const Color(0xFFF7FAFC),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Filter Status Chips (All, My Specialty, Needs Appraisal, Requested, Certified)
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _buildFilterChip('All Marketplace Items', 'all'),
                          const SizedBox(width: 8),
                          _buildFilterChip('My Specialty ($specialization)', 'my_specialty'),
                          const SizedBox(width: 8),
                          _buildFilterChip('Needs Appraisal', 'needs_appraisal'),
                          const SizedBox(width: 8),
                          _buildFilterChip('Owner Requested', 'requested'),
                          const SizedBox(width: 8),
                          _buildFilterChip('Already Certified', 'certified'),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),

                    // Category Chips
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: _categories.map((cat) {
                          final isSelected = _selectedCategory == cat;
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(cat, style: TextStyle(fontSize: 11, color: isSelected ? Colors.white : Colors.black87)),
                              selected: isSelected,
                              selectedColor: const Color(0xFF98259A),
                              backgroundColor: Colors.grey.shade100,
                              onSelected: (val) {
                                if (val) setState(() => _selectedCategory = cat);
                              },
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                ),
              ),

              // Tab Bar
              Container(
                color: Colors.white,
                child: TabBar(
                  controller: _tabController,
                  labelColor: const Color(0xFF98259A),
                  unselectedLabelColor: Colors.grey,
                  indicatorColor: const Color(0xFF98259A),
                  indicatorWeight: 3,
                  tabs: const [
                    Tab(text: 'Browse & Rate Items'),
                    Tab(text: 'My Certified Appraisals'),
                  ],
                ),
              ),

              // Tab Bar View
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _buildBrowseAndRateTab(uid, specialization),
                    _buildCertifiedHistoryTab(uid),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildFilterChip(String label, String type) {
    final isSelected = _filterType == type;
    return InkWell(
      onTap: () => setState(() => _filterType = type),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF98259A).withValues(alpha: 0.12) : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected ? const Color(0xFF98259A) : Colors.grey.shade300,
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
            color: isSelected ? const Color(0xFF98259A) : Colors.grey.shade700,
          ),
        ),
      ),
    );
  }

  Widget _buildHeaderStat(String title, String val) {
    return Column(
      children: [
        Text(title, style: const TextStyle(color: Colors.white60, fontSize: 10, fontWeight: FontWeight.bold)),
        const SizedBox(height: 2),
        Text(val, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
      ],
    );
  }

  Widget _buildBrowseAndRateTab(String uid, String specialization) {
    return StreamBuilder<QuerySnapshot>(
      stream: _itemsStream,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator(color: Color(0xFF98259A)));
        }

        final allDocs = snapshot.data?.docs ?? [];
        final filteredDocs = allDocs.where((doc) {
          final data = doc.data() as Map<String, dynamic>;
          final ownerId = (data['ownerId'] ?? '').toString();
          // Exclude appraiser's own items from being appraised by themselves
          if (uid.isNotEmpty && ownerId == uid) return false;

          final isCertified = data['appraisalStatus'] == 'certified';
          final isRequested = data['appraisalRequested'] == true;
          final category = (data['category'] ?? '').toString();
          final title = (data['name'] ?? data['title'] ?? '').toString().toLowerCase();
          final owner = (data['ownerName'] ?? '').toString().toLowerCase();

          // Exclude prohibited high-value / titled categories
          if (ItemCategories.isExcludedCategory(category)) {
            return false;
          }

          // Category filter
          if (!ItemCategories.matchesCategoryFilter(
            itemCategory: category,
            selectedFilter: _selectedCategory,
          )) {
            return false;
          }

          // Search query filter
          if (_searchQuery.isNotEmpty && !title.contains(_searchQuery) && !owner.contains(_searchQuery)) {
            return false;
          }

          // Status filter
          if (_filterType == 'my_specialty' &&
              !AppraisalModel.canAppraiseItem(
                appraiserSpecialty: specialization,
                itemCategory: category,
              )) {
            return false;
          }
          if (_filterType == 'needs_appraisal' && isCertified) return false;
          if (_filterType == 'requested' && !isRequested) return false;
          if (_filterType == 'certified' && !isCertified) return false;

          return true;
        }).toList();

        if (filteredDocs.isEmpty) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.search_off_rounded, size: 55, color: Colors.grey),
                const SizedBox(height: 12),
                const Text(
                  'No items found matching criteria',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                Text(
                  'Try adjusting your search query or filters above.',
                  style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                ),
              ],
            ),
          );
        }

        return ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: filteredDocs.length,
          itemBuilder: (context, index) {
            final doc = filteredDocs[index];
            final itemData = doc.data() as Map<String, dynamic>;
            final title = itemData['name'] ?? itemData['title'] ?? 'Unnamed Item';
            final ownerName = itemData['ownerName'] ?? 'Lender';
            final price = '₱${itemData['price'] ?? 0}/day';
            final category = itemData['category'] ?? 'General';
            final isCertified = itemData['appraisalStatus'] == 'certified';
            final isRequested = itemData['appraisalRequested'] == true;
            final canAppraiseSpecialty = AppraisalModel.canAppraiseItem(
              appraiserSpecialty: specialization,
              itemCategory: category.toString(),
            );

            final fnScore = itemData['functionScore'];
            final cosScore = itemData['cosmeticScore'];
            final condition = itemData['conditionGrade'] ?? itemData['condition'];

            List<String> imgs = [];
            if (itemData['imageUrls'] is List && (itemData['imageUrls'] as List).isNotEmpty) {
              imgs = List<String>.from(itemData['imageUrls']);
            } else if (itemData['imageUrl'] is String && (itemData['imageUrl'] as String).isNotEmpty) {
              imgs = [itemData['imageUrl']];
            }

            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              elevation: 1.5,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: imgs.isNotEmpty
                              ? Image.network(
                                  imgs[0],
                                  width: 75,
                                  height: 75,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => Container(width: 75, height: 75, color: Colors.grey[200]),
                                )
                              : Container(width: 75, height: 75, color: Colors.grey[200], child: const Icon(Icons.inventory_2)),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      title,
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (isCertified)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.green.withValues(alpha: 0.15),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.verified, size: 10, color: Colors.green),
                                          SizedBox(width: 2),
                                          Text(
                                            'CERTIFIED',
                                            style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.green),
                                          ),
                                        ],
                                      ),
                                    )
                                  else if (isRequested)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.orange.withValues(alpha: 0.15),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: const Text(
                                        'OWNER REQUESTED',
                                        style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.orange),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text('Category: $category • Owner: $ownerName', style: TextStyle(fontSize: 11, color: Colors.grey[600])),
                              const SizedBox(height: 4),
                              Row(
                                children: [
                                  Text(
                                    price,
                                    style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF98259A), fontSize: 13),
                                  ),
                                  if (isCertified && condition != null) ...[
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: AppraisalModel.getConditionColor(condition.toString()).withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        condition.toString(),
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: AppraisalModel.getConditionColor(condition.toString()),
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),

                    // Appraisal Rating breakdown if already certified
                    if (isCertified && fnScore != null && cosScore != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF7FAFC),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.grey.shade200),
                        ),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 4,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text('Function: $fnScore/10', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF98259A))),
                            Text('Cosmetic: $cosScore/10', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF0284C7))),
                            if (itemData['appraisalValue'] != null)
                              Text('Est. Value: ₱${itemData['appraisalValue']} (Private)', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF059669))),
                          ],
                        ),
                      ),
                      if (itemData['documentedDefects'] is List && (itemData['documentedDefects'] as List).isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            const Icon(Icons.report_problem_outlined, size: 13, color: Color(0xFFD97706)),
                            const SizedBox(width: 4),
                            Text(
                              '${(itemData['documentedDefects'] as List).length} pre-existing defect(s) documented',
                              style: const TextStyle(fontSize: 10, color: Color(0xFFD97706), fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                      ],
                    ],

                    const SizedBox(height: 10),

                    // Action Buttons (View Item & Message to Appraise)
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => ItemDetailScreen(itemData: itemData, itemId: doc.id),
                                ),
                              );
                            },
                            icon: const Icon(Icons.visibility_outlined, size: 14),
                            label: const Text('View', style: TextStyle(fontSize: 11)),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.grey.shade800,
                              side: BorderSide(color: Colors.grey.shade300),
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: ElevatedButton.icon(
                            onPressed: canAppraiseSpecialty
                                ? () => _startAppraisalFlow(
                                      context,
                                      itemData,
                                      doc.id,
                                      appraiserSpecialty: specialization,
                                    )
                                : null,
                            icon: Icon(
                              !canAppraiseSpecialty
                                  ? Icons.lock_outline_rounded
                                  : (isCertified ? Icons.edit_note_rounded : Icons.handshake_outlined),
                              size: 15,
                            ),
                            label: Text(
                              !canAppraiseSpecialty
                                  ? 'Locked ($specialization Only)'
                                  : (isCertified ? 'Re-Appraise (Chat)' : 'Message & Appraise'),
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF98259A),
                              foregroundColor: Colors.white,
                              disabledBackgroundColor: Colors.grey.shade200,
                              disabledForegroundColor: Colors.grey.shade600,
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildCertifiedHistoryTab(String uid) {
    return StreamBuilder<QuerySnapshot>(
      stream: _certifiedItemsStream,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator(color: Color(0xFF98259A)));
        }

        final docs = snapshot.data?.docs ?? [];
        if (docs.isEmpty) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.history_toggle_off, size: 60, color: Colors.grey),
                const SizedBox(height: 12),
                const Text('No Certified Appraisals Yet', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text('Browse marketplace items and submit your Function & Cosmetic ratings!', style: TextStyle(fontSize: 12, color: Colors.grey[600])),
              ],
            ),
          );
        }

        return ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: docs.length,
          itemBuilder: (context, index) {
            final doc = docs[index];
            final itemData = doc.data() as Map<String, dynamic>;
            final title = itemData['name'] ?? itemData['title'] ?? 'Unnamed Item';
            final certId = itemData['appraisalCertificateId'] ?? 'CERT-UNKNOWN';
            final appValue = (itemData['appraisalValue'] as num?)?.toDouble() ?? 0.0;
            final condition = itemData['conditionGrade'] ?? 'Certified';
            final fnScore = itemData['functionScore'] ?? '-';
            final cosScore = itemData['cosmeticScore'] ?? '-';

            return Card(
              margin: const EdgeInsets.only(bottom: 12),
              elevation: 1.5,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: const BoxDecoration(
                            color: Color(0xFFFBEBFB),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.verified, color: Color(0xFF98259A)),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                              Text('Certificate ID: $certId', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.amber)),
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '₱${appValue.toStringAsFixed(0)}',
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF059669)),
                                ),
                                if (itemData['isOwnerMeetupVerified'] == true) ...[
                                  const SizedBox(width: 4),
                                  const Tooltip(
                                    message: 'Verified In-Person Meetup',
                                    child: Icon(Icons.handshake, size: 14, color: Color(0xFF059669)),
                                  ),
                                ],
                              ],
                            ),
                            const Text('Estimated Value (Private)', style: TextStyle(fontSize: 9, color: Colors.grey)),
                          ],
                        ),
                      ],
                    ),
                    const Divider(height: 18),
                    Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('Function: $fnScore/10', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF98259A))),
                        Text('Cosmetic: $cosScore/10', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0284C7))),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: AppraisalModel.getConditionColor(condition.toString()).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            condition.toString(),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: AppraisalModel.getConditionColor(condition.toString()),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => ItemDetailScreen(itemData: itemData, itemId: doc.id),
                                ),
                              );
                            },
                            icon: const Icon(Icons.visibility_outlined, size: 14),
                            label: const Text('View Certificate & Item', style: TextStyle(fontSize: 11)),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.grey.shade800,
                              side: BorderSide(color: Colors.grey.shade300),
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: () => _openAppraisalModal(context, itemData, doc.id),
                            icon: const Icon(Icons.edit_note, size: 16),
                            label: const Text('Edit Valuation', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF98259A),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
