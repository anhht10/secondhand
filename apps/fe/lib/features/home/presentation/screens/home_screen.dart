import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../app/router/route_names.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_spacing.dart';
import '../../../../app/theme/app_typography.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/rm_empty_state.dart';
import '../../../../core/widgets/rm_error_state.dart';
import '../../../ai/on_device/on_device_ai_providers.dart';
import '../../../ai/on_device/visual_search_models.dart';
import '../../../ai/presentation/providers/ai_providers.dart';
import '../../../auth/presentation/controllers/auth_controller.dart';
import '../../../categories/data/models/category_model.dart';
import '../../../categories/presentation/providers/category_providers.dart';
import '../../../categories/presentation/widgets/category_selector_bar.dart';
import '../../../products/presentation/providers/product_providers.dart';
import '../../../products/presentation/widgets/filter_sort_sheet.dart';
import '../../../products/presentation/widgets/product_card.dart';
import '../../../wishlist/presentation/providers/wishlist_providers.dart';

/// Home Discovery Feed (`05 - Home Feed`, `06 - Search & Results`, `08 - Offline Cached Mode`).
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final ImagePicker _imagePicker = ImagePicker();
  Timer? _debounceTimer;

  bool _isRunningVisualSearch = false;
  VisualSearchResult? _visualSearchResult;
  List<VisualSimilarityMatch>? _visualSimilarityMatches;
  bool _useVisualSimilarityMode = true;
  String? _visualSearchError;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _searchController.dispose();
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final maxScroll = _scrollController.position.maxScrollExtent;
    final currentScroll = _scrollController.offset;
    if (currentScroll >= maxScroll - 280) {
      ref.read(productFeedControllerProvider.notifier).loadMore();
    }
  }

  void _onSearchChanged(String value) {
    setState(() {});
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      ref.read(productFeedControllerProvider.notifier).setSearchKeyword(value);
    });
  }

  void _clearSearch() {
    _debounceTimer?.cancel();
    _searchController.clear();
    setState(() {
      _visualSearchResult = null;
      _visualSimilarityMatches = null;
      _useVisualSimilarityMode = true;
      _visualSearchError = null;
    });
    ref.read(productFeedControllerProvider.notifier).setSearchKeyword('');
  }

  void _clearVisualSearch() {
    setState(() {
      _visualSearchResult = null;
      _visualSimilarityMatches = null;
      _useVisualSimilarityMode = true;
      _visualSearchError = null;
    });
    if (_searchController.text.isNotEmpty) {
      _searchController.clear();
      ref.read(productFeedControllerProvider.notifier).clearFilters();
    }
  }

  Future<void> _showVisualSearchSourceSheet() async {
    if (_isRunningVisualSearch) return;
    if (kIsWeb) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Tìm kiếm bằng ảnh On-Device (.tflite) hỗ trợ trên ứng dụng Android/iOS. Trên Web, vui lòng nhập từ khóa.',
          ),
        ),
      );
      return;
    }

    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            0,
            AppSpacing.lg,
            AppSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.primaryTintBg,
                      borderRadius: AppSpacing.borderRadiusMd,
                    ),
                    child: const Icon(
                      Icons.document_scanner_outlined,
                      color: AppColors.primary,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Tìm sản phẩm bằng hình ảnh',
                          style: AppTypography.titleMedium,
                        ),
                        Text(
                          'AI chạy 100% trên thiết bị (.tflite) • Hoạt động cả ngoại tuyến',
                          style: AppTypography.bodySmall.copyWith(fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: AppColors.primaryTintBg,
                  child: Icon(Icons.photo_camera_outlined, color: AppColors.primary),
                ),
                title: const Text('Chụp ảnh sản phẩm'),
                subtitle: const Text('Dùng camera nhận diện đồ vật trực tiếp'),
                onTap: () => Navigator.of(ctx).pop(ImageSource.camera),
              ),
              ListTile(
                leading: const CircleAvatar(
                  backgroundColor: AppColors.primaryTintBg,
                  child: Icon(Icons.photo_library_outlined, color: AppColors.primary),
                ),
                title: const Text('Chọn ảnh từ thư viện'),
                subtitle: const Text('Nhận diện vật thể từ ảnh có sẵn trong máy'),
                onTap: () => Navigator.of(ctx).pop(ImageSource.gallery),
              ),
            ],
          ),
        ),
      ),
    );

    if (source == null || !mounted) return;
    await _runVisualSearch(source);
  }

  Future<void> _runVisualSearch(ImageSource source) async {
    try {
      final picked = await _imagePicker.pickImage(
        source: source,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 85,
      );
      if (picked == null || !mounted) return;

      setState(() {
        _isRunningVisualSearch = true;
        _visualSearchError = null;
      });

      final imageBytes = await picked.readAsBytes();
      final result = await ref
          .read(visualSearchServiceProvider)
          .classifyImage(imageBytes, topK: 3);

      if (!mounted) return;

      if (!result.isSupportedPlatform) {
        setState(() {
          _isRunningVisualSearch = false;
          _visualSearchError = result.unsupportedMessage;
        });
        return;
      }

      List<VisualSimilarityMatch>? similarityMatches;
      final keywords = result.candidates
          .map((c) => c.searchKeyword)
          .toList(growable: false);

      if (result.hasEmbedding) {
        final remoteRes = await ref
            .read(aiRepositoryProvider)
            .matchVisualSimilarity(
              embedding: result.embedding,
              keywords: keywords,
              topK: 12,
            );
        if (!mounted) return;
        remoteRes.when(
          success: (remoteData, _, _) {
            if (remoteData.embeddings.isNotEmpty) {
              unawaited(
                ref
                    .read(localPreferencesProvider)
                    ?.saveCachedProductEmbeddings(remoteData.embeddings),
              );
            }
            if (remoteData.matches.isNotEmpty) {
              similarityMatches = remoteData.matches;
            }
          },
          failure: (_) {},
        );

        // Offline / Fallback Cosine Similarity against cached product embeddings
        if (similarityMatches == null) {
          final cachedEmbs = ref
                  .read(localPreferencesProvider)
                  ?.readCachedProductEmbeddings() ??
              const <String, List<double>>{};
          if (cachedEmbs.isNotEmpty) {
            final localProducts =
                ref.read(productFeedControllerProvider).items;
            final localRanked = VisualSimilarityMath.rankLocally(
              products: localProducts,
              queryEmbedding: result.embedding,
              cachedEmbeddings: cachedEmbs,
              keywords: keywords,
            );
            if (localRanked.isNotEmpty) {
              similarityMatches = localRanked;
            }
          }
        }
      }

      if (!mounted) return;

      final top = result.topPrediction;
      setState(() {
        _isRunningVisualSearch = false;
        _visualSearchResult = result;
        _visualSimilarityMatches = similarityMatches;
        _useVisualSimilarityMode =
            similarityMatches != null && similarityMatches!.isNotEmpty;
      });

      if (top != null) {
        _debounceTimer?.cancel();
        _searchController.text = top.searchKeyword;
        if (!_useVisualSimilarityMode) {
          await ref
              .read(productFeedControllerProvider.notifier)
              .setSearchKeyword(top.searchKeyword);
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isRunningVisualSearch = false;
        _visualSearchError =
            'Không thể nhận diện hình ảnh trên thiết bị: $e';
      });
    }
  }

  CategoryModel? _findCategoryBySlug(
    List<CategoryModel>? categories,
    String slug,
  ) {
    if (categories == null) return null;
    for (final cat in categories) {
      if (cat.slug == slug) return cat;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final feedState = ref.watch(productFeedControllerProvider);
    final categoriesAsync = ref.watch(categoriesProvider);
    final wishlistState = ref.watch(wishlistControllerProvider);
    final localPrefs = ref.watch(localPreferencesProvider);
    final hasLocalDraft =
        localPrefs?.readListingDraftJson()?.isNotEmpty ?? false;
    final cachedTimestamp = localPrefs?.readCachedProductsTimestamp();

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        titleSpacing: AppSpacing.lg,
        title: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: AppColors.primary,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.storefront_rounded,
                color: Colors.white,
                size: 20,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'ReMarket',
                    style: AppTypography.titleLarge,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    'Chợ đồ cũ minh bạch & AI thẩm định',
                    style: AppTypography.bodySmall.copyWith(fontSize: 11),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Đơn mua & Đơn bán của tôi',
            onPressed: () => context.push(RouteNames.myOrdersPath),
            icon: const Icon(Icons.receipt_long_outlined),
          ),
          IconButton(
            tooltip: 'Sản phẩm yêu thích',
            onPressed: () => context.push(RouteNames.wishlistPath),
            icon: Badge(
              isLabelVisible: wishlistState.wishlistIds.isNotEmpty,
              label: Text('${wishlistState.wishlistIds.length}'),
              child: const Icon(Icons.favorite_border_rounded),
            ),
          ),
          IconButton(
            tooltip: 'Đăng tin bán mới',
            onPressed: () => context.go(RouteNames.createListingPath),
            icon: const Icon(
              Icons.add_circle_outline_rounded,
              color: AppColors.primary,
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
        ],
      ),
      body: RefreshIndicator(
        color: AppColors.primary,
        onRefresh: () async {
          ref.invalidate(categoriesProvider);
          await ref.read(productFeedControllerProvider.notifier).refresh();
        },
        child: CustomScrollView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            // 1. Top Search & Filter Bar
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.lg,
                  AppSpacing.sm,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchController,
                        onChanged: _onSearchChanged,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (val) {
                          _debounceTimer?.cancel();
                          ref
                              .read(productFeedControllerProvider.notifier)
                              .setSearchKeyword(val);
                        },
                        decoration: InputDecoration(
                          hintText: 'Tìm iPhone, MacBook, bàn phím, xe đạp...',
                          prefixIcon: const Icon(
                            Icons.search_rounded,
                            color: AppColors.textMuted,
                          ),
                          suffixIcon: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_searchController.text.isNotEmpty)
                                IconButton(
                                  tooltip: 'Xóa từ khóa',
                                  icon: const Icon(Icons.clear_rounded, size: 18),
                                  onPressed: _clearSearch,
                                ),
                              IconButton(
                                key: const Key('visual_search_button'),
                                tooltip: 'Tìm bằng ảnh (AI trên thiết bị)',
                                icon: _isRunningVisualSearch
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : Icon(
                                        Icons.photo_camera_outlined,
                                        color: _visualSearchResult != null
                                            ? AppColors.primary
                                            : AppColors.textSecondary,
                                      ),
                                onPressed: _showVisualSearchSourceSheet,
                              ),
                            ],
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.md,
                            vertical: 12,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Badge(
                      isLabelVisible: feedState.query.hasActiveFilters,
                      backgroundColor: AppColors.primary,
                      child: Material(
                        color: feedState.query.hasActiveFilters
                            ? AppColors.primaryTintBg
                            : AppColors.surface,
                        borderRadius: AppSpacing.borderRadiusMd,
                        child: InkWell(
                          borderRadius: AppSpacing.borderRadiusMd,
                          onTap: () {
                            FilterSortSheet.show(
                              context: context,
                              initialQuery: feedState.query,
                              onApply: (updatedQuery) {
                                ref
                                    .read(
                                      productFeedControllerProvider.notifier,
                                    )
                                    .applyFilters(updatedQuery);
                              },
                            );
                          },
                          child: Container(
                            height: 48,
                            width: 48,
                            decoration: BoxDecoration(
                              borderRadius: AppSpacing.borderRadiusMd,
                              border: Border.all(
                                color: feedState.query.hasActiveFilters
                                    ? AppColors.primary
                                    : AppColors.border,
                              ),
                            ),
                            child: Icon(
                              Icons.tune_rounded,
                              color: feedState.query.hasActiveFilters
                                  ? AppColors.primary
                                  : AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // 1b. On-Device Visual Search Result Card
            if (_isRunningVisualSearch)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.xs,
                  ),
                  child: Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: AppColors.primaryTintBg,
                      borderRadius: AppSpacing.borderRadiusMd,
                      border: Border.all(color: AppColors.primaryTintBorder),
                    ),
                    child: Row(
                      children: [
                        const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2.2),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Text(
                            'Đang phân tích ảnh bằng mô hình MobileNetV2 trên thiết bị...',
                            style: AppTypography.bodySmall.copyWith(
                              color: AppColors.primaryDark,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

            if (_visualSearchError != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.xs,
                  ),
                  child: RmErrorBanner(
                    message: _visualSearchError!,
                    onDismiss: () => setState(() => _visualSearchError = null),
                  ),
                ),
              ),

            if (_visualSearchResult != null &&
                _visualSearchResult!.topPrediction != null)
              SliverToBoxAdapter(
                child: _buildVisualSearchResultCard(
                  result: _visualSearchResult!,
                  categories: categoriesAsync.valueOrNull,
                ),
              ),

            // 2. Offline Cached Mode Warning Banner (`08 - Offline Cached Mode`)
            if (feedState.isFromOfflineCache)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.xs,
                  ),
                  child: Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: AppColors.warningBg,
                      borderRadius: AppSpacing.borderRadiusMd,
                      border: Border.all(color: AppColors.warningBorder),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.wifi_off_rounded,
                          color: AppColors.warningText,
                          size: 20,
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Chế độ ngoại tuyến — Đang xem dữ liệu đã lưu',
                                style: AppTypography.bodySmall.copyWith(
                                  color: AppColors.warningText,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (cachedTimestamp != null)
                                Text(
                                  'Cập nhật lần cuối: ${AppFormatters.formatRelativeDate(cachedTimestamp)}',
                                  style: AppTypography.bodySmall.copyWith(
                                    color: AppColors.warningText,
                                    fontSize: 11,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            ref
                                .read(productFeedControllerProvider.notifier)
                                .refresh();
                          },
                          child: const Text('Thử lại'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

            // 3. Saved Local Draft Banner (`F09`)
            if (hasLocalDraft)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.xs,
                  ),
                  child: Material(
                    color: AppColors.primaryTintBg,
                    borderRadius: AppSpacing.borderRadiusMd,
                    child: InkWell(
                      borderRadius: AppSpacing.borderRadiusMd,
                      onTap: () => context.go(RouteNames.createListingPath),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.md,
                          vertical: AppSpacing.sm + 2,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: AppSpacing.borderRadiusMd,
                          border: Border.all(color: AppColors.primaryTintBorder),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.edit_note_rounded,
                              color: AppColors.primaryDark,
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Text(
                                'Bạn có bản nháp tin đăng chưa hoàn tất. Nhấn để tiếp tục!',
                                style: AppTypography.bodySmall.copyWith(
                                  color: AppColors.primaryDark,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const Icon(
                              Icons.arrow_forward_ios_rounded,
                              size: 14,
                              color: AppColors.primaryDark,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),

            // 4. AI Shopping Assistant Banner (`AI 4`)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.xs,
                ),
                child: Material(
                  color: AppColors.primary,
                  borderRadius: AppSpacing.borderRadiusLg,
                  child: InkWell(
                    borderRadius: AppSpacing.borderRadiusLg,
                    onTap: () => context.push(RouteNames.aiChatPath),
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.18),
                              borderRadius: AppSpacing.borderRadiusMd,
                            ),
                            child: const Icon(
                              Icons.auto_awesome_rounded,
                              color: Colors.white,
                              size: 24,
                            ),
                          ),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Trợ lý Mua sắm ReMarket AI',
                                  style: AppTypography.titleMedium.copyWith(
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Tư vấn chọn đồ cũ hợp ngân sách & soi khuyết điểm tự động',
                                  style: AppTypography.bodySmall.copyWith(
                                    color: Colors.white.withValues(alpha: 0.9),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right_rounded,
                            color: Colors.white,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // 5. Category Horizontal Selector Bar
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: categoriesAsync.when(
                  data: (categories) => CategorySelectorBar(
                    categories: categories,
                    selectedCategoryId: feedState.query.categoryId,
                    onCategorySelected: (categoryId) {
                      ref
                          .read(productFeedControllerProvider.notifier)
                          .selectCategory(categoryId);
                    },
                  ),
                  loading: () => const SizedBox(height: 44),
                  error: (_, _) => const SizedBox.shrink(),
                ),
              ),
            ),

            // 6. Active Filters & Total Count Header
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.lg,
                  AppSpacing.sm,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        (_visualSimilarityMatches != null &&
                                _useVisualSimilarityMode)
                            ? 'Ảnh tương đồng nhất (${_visualSimilarityMatches!.length} sản phẩm)'
                            : (feedState.query.hasActiveFilters
                                ? 'Kết quả lọc (${feedState.meta?.total ?? feedState.items.length} sản phẩm)'
                                : 'Tin đăng mới nhất (${feedState.meta?.total ?? feedState.items.length})'),
                        style: AppTypography.titleMedium,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (feedState.query.hasActiveFilters ||
                        _visualSearchResult != null)
                      TextButton.icon(
                        onPressed: () {
                          _searchController.clear();
                          setState(() {
                            _visualSearchResult = null;
                            _visualSimilarityMatches = null;
                            _useVisualSimilarityMode = true;
                            _visualSearchError = null;
                          });
                          ref
                              .read(productFeedControllerProvider.notifier)
                              .clearFilters();
                        },
                        icon: const Icon(Icons.filter_alt_off_rounded, size: 16),
                        label: const Text('Bỏ lọc'),
                      ),
                  ],
                ),
              ),
            ),

            // 7. Product Grid / Loading Skeletons / Empty / Error States
            if (_visualSimilarityMatches != null && _useVisualSimilarityMode)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  0,
                  AppSpacing.lg,
                  AppSpacing.xl,
                ),
                sliver: SliverGrid(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 220,
                    mainAxisSpacing: AppSpacing.md,
                    crossAxisSpacing: AppSpacing.md,
                    childAspectRatio: 0.68,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final match = _visualSimilarityMatches![index];
                      return ProductCard(
                        product: match.product,
                        visualSimilarity: match.similarity,
                        onTap: () => context.push(
                          RouteNames.productDetail(match.product.id),
                        ),
                      );
                    },
                    childCount: _visualSimilarityMatches!.length,
                  ),
                ),
              )
            else if (feedState.isLoading && feedState.items.isEmpty)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                sliver: SliverGrid(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 220,
                    mainAxisSpacing: AppSpacing.md,
                    crossAxisSpacing: AppSpacing.md,
                    childAspectRatio: 0.68,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => const ProductCardSkeleton(),
                    childCount: 6,
                  ),
                ),
              )
            else if (feedState.error != null && feedState.items.isEmpty)
              SliverToBoxAdapter(
                child: RmErrorState(
                  message: feedState.error!.message,
                  onRetry: () => ref
                      .read(productFeedControllerProvider.notifier)
                      .loadInitial(),
                ),
              )
            else if (feedState.items.isEmpty)
              SliverToBoxAdapter(
                child: RmEmptyState(
                  icon: Icons.search_off_rounded,
                  title: 'Không tìm thấy sản phẩm phù hợp',
                  subtitle: feedState.query.hasActiveFilters
                      ? 'Hãy thử mở rộng khoảng giá hoặc xóa bớt bộ lọc hiện tại.'
                      : 'Chưa có sản phẩm nào trên sàn. Hãy là người đầu tiên đăng bán!',
                  actionLabel: feedState.query.hasActiveFilters
                      ? 'Xóa tất cả bộ lọc'
                      : 'Đăng bán ngay',
                  onAction: () {
                    if (feedState.query.hasActiveFilters) {
                      _searchController.clear();
                      setState(() {
                        _visualSearchResult = null;
                        _visualSearchError = null;
                      });
                      ref
                          .read(productFeedControllerProvider.notifier)
                          .clearFilters();
                    } else {
                      context.go(RouteNames.createListingPath);
                    }
                  },
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  0,
                  AppSpacing.lg,
                  AppSpacing.xl,
                ),
                sliver: SliverGrid(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 220,
                    mainAxisSpacing: AppSpacing.md,
                    crossAxisSpacing: AppSpacing.md,
                    childAspectRatio: 0.68,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final product = feedState.items[index];
                      return ProductCard(
                        product: product,
                        onTap: () => context.push(
                          RouteNames.productDetail(product.id),
                        ),
                      );
                    },
                    childCount: feedState.items.length,
                  ),
                ),
              ),

            // 8. Infinite Scroll Loading Footer
            if (feedState.isLoadingMore)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(AppSpacing.lg),
                  child: Center(
                    child: SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildVisualSearchResultCard({
    required VisualSearchResult result,
    required List<CategoryModel>? categories,
  }) {
    final top = result.topPrediction!;
    final matchedCategory = _findCategoryBySlug(categories, top.categorySlug);
    final currentKeyword = _searchController.text.trim();

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.xs,
      ),
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: AppSpacing.borderRadiusMd,
          border: Border.all(color: AppColors.primaryTintBorderStrong),
          boxShadow: [
            BoxShadow(
              color: AppColors.primary.withValues(alpha: 0.06),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (result.imageBytes != null) ...[
                  ClipRRect(
                    borderRadius: AppSpacing.borderRadiusSm,
                    child: Image.memory(
                      result.imageBytes!,
                      width: 54,
                      height: 54,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.primaryTintBg,
                              borderRadius: AppSpacing.borderRadiusSm,
                            ),
                            child: Text(
                              'Visual Search On-Device • ${result.inferenceTimeMs} ms',
                              style: AppTypography.bodySmall.copyWith(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.primaryDark,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.successBg,
                              borderRadius: AppSpacing.borderRadiusSm,
                            ),
                            child: Text(
                              '${top.confidencePercent}% tự tin',
                              style: AppTypography.bodySmall.copyWith(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.successText,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        top.displayNameVi,
                        style: AppTypography.titleMedium.copyWith(fontSize: 14.5),
                      ),
                      Text(
                        'Nhãn mô hình: ${top.rawLabel} • Danh mục: ${top.categoryLabelVi}',
                        style: AppTypography.bodySmall.copyWith(fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Đóng kết quả nhận diện ảnh',
                  onPressed: _clearVisualSearch,
                  icon: const Icon(Icons.close_rounded, size: 18),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (_visualSimilarityMatches != null &&
                    _visualSimilarityMatches!.isNotEmpty)
                  ChoiceChip(
                    avatar: const Icon(Icons.hub_outlined, size: 14),
                    label: Text(
                      'Ảnh giống nhất (${_visualSimilarityMatches!.length})',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    selected: _useVisualSimilarityMode,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) {
                      setState(() => _useVisualSimilarityMode = true);
                    },
                  ),
                for (final candidate in result.candidates)
                  ChoiceChip(
                    label: Text(
                      '${candidate.searchKeyword} (${candidate.confidencePercent}%)',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    selected: !_useVisualSimilarityMode &&
                        currentKeyword == candidate.searchKeyword,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) {
                      _debounceTimer?.cancel();
                      _searchController.text = candidate.searchKeyword;
                      setState(() => _useVisualSimilarityMode = false);
                      ref
                          .read(productFeedControllerProvider.notifier)
                          .setSearchKeyword(candidate.searchKeyword);
                    },
                  ),
                if (matchedCategory != null)
                  ActionChip(
                    avatar: const Icon(Icons.category_outlined, size: 14),
                    label: Text(
                      'Lọc ${matchedCategory.name}',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      setState(() => _useVisualSimilarityMode = false);
                      ref
                          .read(productFeedControllerProvider.notifier)
                          .selectCategory(matchedCategory.id);
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
