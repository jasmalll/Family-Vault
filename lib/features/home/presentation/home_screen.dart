import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/palette.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/section_types.dart';
import '../../../shared/widgets/empty_state.dart';
import '../../../shared/widgets/neu_surface.dart';
import '../../../shared/widgets/theme_menu_button.dart';
import '../../auth/application/auth_controller.dart';
import '../../bills/application/bills_providers.dart';
import '../../bills/domain/bill_logic.dart';
import '../../documents/application/document_service.dart';
import '../../sections/presentation/section_dialogs.dart';
import '../application/home_providers.dart';
import '../sections_provider.dart';
import 'home_widgets.dart';
import 'search_results.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final _controller = TextEditingController();
  Timer? _debounce;
  String _query = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => ref.read(documentServiceProvider).sweepOrphans(),
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _query = value.trim());
    });
  }

  void _clear() {
    _debounce?.cancel();
    _controller.clear();
    setState(() => _query = '');
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.read(authControllerProvider.notifier);
    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0,
        centerTitle: false,
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.shield_outlined),
            SizedBox(width: 10),
            Flexible(
              child: Text('Family Vault', overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
        actions: [
          const ThemeMenuButton(),
          IconButton(
            tooltip: 'Settings & security',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => context.push('/settings'),
          ),
          IconButton(
            tooltip: 'Lock vault',
            icon: const Icon(Icons.lock_outline),
            onPressed: auth.lock,
          ),
          IconButton(
            tooltip: 'Sign out',
            icon: const Icon(Icons.logout),
            onPressed: auth.logout,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: VaultSearchField(
              controller: _controller,
              onChanged: _onChanged,
              onClear: _clear,
            ),
          ),
          Expanded(
            child: _query.isEmpty
                ? const _Dashboard()
                : SearchResultsView(query: _query),
          ),
        ],
      ),
    );
  }
}

class _Dashboard extends ConsumerWidget {
  const _Dashboard();

  static const _gridDelegate = SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: 2,
    mainAxisSpacing: 18,
    crossAxisSpacing: 18,
    mainAxisExtent: 156,
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sectionsAsync = ref.watch(sectionsProvider);
    final counts = ref.watch(documentCountsProvider).value ?? const {};
    final bills = ref.watch(billsProvider).value ?? const [];
    final billSummary = summarizeBills(
      bills.map((b) =>
          (amountPaise: b.amountPaise, dueDate: b.dueDate, isPaid: b.isPaid)),
      DateTime.now(),
    );
    final billsSubtitle = billSummary.overdueCount > 0
        ? '${billSummary.overdueCount} overdue · ${formatRupees(billSummary.unpaidPaise)} unpaid'
        : billSummary.unpaidCount > 0
            ? '${formatRupees(billSummary.unpaidPaise)} unpaid'
            : 'Household bills, due dates & receipts';

    return sectionsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => EmptyState(
        icon: Icons.error_outline,
        title: 'Could not open the vault',
        message: '$e',
      ),
      data: (all) {
        final members = all.where((s) => s.type == SectionType.member).toList();
        final billSections =
            all.where((s) => s.type == SectionType.bills).toList();
        final custom = all.where((s) => s.type == SectionType.custom).toList();

        void open(Section s) => context.push('/section/${s.id}');

        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 40),
          children: [
            const SectionHeading('Members'),
            GridView(
              shrinkWrap: true,
              clipBehavior: Clip.none,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: _gridDelegate,
              children: [
                for (final s in members)
                  SectionCard(
                    section: s,
                    count: counts[s.id] ?? 0,
                    onTap: () => open(s),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            const SectionHeading('Household'),
            for (final s in billSections)
              BillsCard(
                section: s,
                unpaidCount: billSummary.unpaidCount,
                subtitle: billsSubtitle,
                alert: billSummary.overdueCount > 0,
                onTap: () => context.push('/bills'),
              ),
            const SizedBox(height: 14),
            SectionHeading(
              'Custom sections',
              trailing: TextButton.icon(
                onPressed: () => showAddSectionDialog(context, ref),
                icon: const Icon(Icons.add),
                label: const Text('Add'),
              ),
            ),
            if (custom.isEmpty)
              _AddHint(onTap: () => showAddSectionDialog(context, ref))
            else
              GridView(
                shrinkWrap: true,
                clipBehavior: Clip.none,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: _gridDelegate,
                children: [
                  for (final s in custom)
                    SectionCard(
                      section: s,
                      count: counts[s.id] ?? 0,
                      onTap: () => open(s),
                      menu: _CustomMenu(section: s),
                    ),
                ],
              ),
          ],
        );
      },
    );
  }
}

class _AddHint extends StatelessWidget {
  const _AddHint({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return NeuSurface(
      onTap: onTap,
      child: Row(
        children: [
          const NeuCircle(icon: Icons.add, size: 44),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              'Create your own sections, like Vehicle, Insurance or Home.',
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(color: p.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}

class _CustomMenu extends ConsumerWidget {
  const _CustomMenu({required this.section});
  final Section section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SizedBox(
      width: 36,
      height: 36,
      child: PopupMenuButton<String>(
        padding: EdgeInsets.zero,
        tooltip: 'Section options',
        icon: const Icon(Icons.more_horiz),
        onSelected: (v) {
          if (v == 'edit') showEditSectionDialog(context, ref, section);
          if (v == 'delete') confirmDeleteSection(context, ref, section);
        },
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'edit', child: Text('Rename / change icon')),
          PopupMenuItem(value: 'delete', child: Text('Delete')),
        ],
      ),
    );
  }
}
