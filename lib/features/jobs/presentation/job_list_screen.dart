import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../core/router/route_names.dart';
import '../../../shared/widgets/global_error_widget.dart';
import '../data/job_model.dart';
import '../providers/job_provider.dart';

class JobListScreen extends ConsumerWidget {
  final String status;

  const JobListScreen({super.key, required this.status});

  static const Color _inkPrimary = Color(0xFF0F172A);
  static const Color _inkSecondary = Color(0xFF64748B);
  static const Color _surfaceCanvas = Color(0xFFF8FAFC);
  static const Color _borderSubtle = Color(0xFFE2E8F0);

  String _normalizeStatus(String raw) {
    switch (raw.trim().toUpperCase()) {
      case 'INCOMING':
      case 'ACCEPTED':
        return 'ACCEPTED';
      case 'ONGOING':
        return 'ONGOING';
      case 'COMPLETED':
        return 'COMPLETED';
      case 'DISPUTED':
        return 'DISPUTED';
      case 'REJECTED':
      case 'REFUSED':
        return 'REFUSED';
      case 'CANCELLED':
        return 'CANCELLED';
      case 'PAYMENT_PENDING':
        return 'PAYMENT_PENDING';
      case 'PAID':
        return 'PAID';
      default:
        return 'ACCEPTED';
    }
  }

  String _getTitle(String normalized) {
    switch (normalized) {
      case 'ACCEPTED':
        return 'Входящие запросы';
      case 'ONGOING':
        return 'Заказы в работе';
      case 'COMPLETED':
        return 'Выполненные заказы';
      case 'PAYMENT_PENDING':
        return 'Ожидают оплаты';
      case 'PAID':
        return 'Оплаченные заказы';
      case 'DISPUTED':
        return 'Спорные ситуации';
      case 'REFUSED':
        return 'Отклонённые заказы';
      case 'CANCELLED':
        return 'Отменённые заказы';
      default:
        return 'Задания';
    }
  }

  Future<void> _safeRefresh(WidgetRef ref, String normalizedStatus) async {
    try {
      await ref.refresh(jobsByStatusProvider(normalizedStatus).future);
    } catch (_) {
      // Error state is rendered by jobsAsync.when
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final normalizedStatus = _normalizeStatus(status);
    final jobsAsync = ref.watch(jobsByStatusProvider(normalizedStatus));
    final bool isBusyRefreshing = jobsAsync.isRefreshing || jobsAsync.isLoading;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: _surfaceCanvas,
      appBar: AppBar(
        centerTitle: false,
        titleSpacing: 4,
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        systemOverlayStyle: SystemUiOverlayStyle.dark,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: _borderSubtle),
        ),
        leading: IconButton(
          tooltip: 'Назад',
          icon: const Icon(LucideIcons.arrow_left, color: _inkPrimary),
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go(AppRoutes.jobDashboard);
            }
          },
        ),
        title: Text(
          _getTitle(normalizedStatus),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 18,
            letterSpacing: -0.2,
            color: _inkPrimary,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Обновить',
            onPressed: isBusyRefreshing
                ? null
                : () => _safeRefresh(ref, normalizedStatus),
            icon: isBusyRefreshing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: _inkPrimary,
                    ),
                  )
                : const Icon(
                    LucideIcons.refresh_cw,
                    size: 19,
                    color: _inkPrimary,
                  ),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: RefreshIndicator(
        color: _inkPrimary,
        onRefresh: () => _safeRefresh(ref, normalizedStatus),
        child: jobsAsync.when(
          loading: () => const Center(
            child: CircularProgressIndicator(color: _inkPrimary),
          ),
          error: (err, _) {
            final message = err is ApiException
                ? err.message
                : ApiException.fromDioException(err).message;
            return LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: GlobalErrorWidget(
                    message: message,
                    onRetry: () => _safeRefresh(ref, normalizedStatus),
                  ),
                ),
              ),
            );
          },
          data: (paginated) {
            final jobs = paginated.jobs;

            if (jobs.isEmpty) {
              return LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(18),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                                border: Border.all(color: _borderSubtle),
                              ),
                              child: const Icon(
                                LucideIcons.folder_open,
                                size: 40,
                                color: Color(0xFF94A3B8),
                              ),
                            ),
                            const SizedBox(height: 16),
                            const Text(
                              'В этой категории пока нет заданий',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                                color: _inkSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }

            return ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(16, 16, 16, bottomInset + 24),
              itemCount: jobs.length,
              itemBuilder: (context, index) {
                final job = jobs[index];
                return _JobCard(
                  job: job,
                  onTap: () => context.push('${AppRoutes.jobDetail}/${job.id}'),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _JobCard extends StatelessWidget {
  final JobModel job;
  final VoidCallback onTap;

  const _JobCard({required this.job, required this.onTap});

  String _formatAddress(JobModel job) {
    final parts = [
      job.city.trim(),
      job.pickupAddress.trim(),
    ].where((s) => s.isNotEmpty).toList();
    return parts.isEmpty ? 'Адрес не указан' : parts.join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final localCreated = job.createdAt?.toLocal();
    final dateStr = localCreated != null
        ? '${localCreated.day.toString().padLeft(2, '0')}.${localCreated.month.toString().padLeft(2, '0')}.${localCreated.year}'
        : '';
    final addressText = _formatAddress(job);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: Color(0xFFE2E8F0)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        job.displayTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '${job.budget.toStringAsFixed(0)} ₽',
                      style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF10B981),
                        fontSize: 17,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: job.isCashJob
                        ? const Color(0xFFECFDF5)
                        : const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        job.isCashJob
                            ? LucideIcons.banknote
                            : LucideIcons.credit_card,
                        size: 13,
                        color: job.isCashJob
                            ? const Color(0xFF059669)
                            : const Color(0xFF2563EB),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        job.isCashJob ? 'Наличные' : 'Карта онлайн',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: job.isCashJob
                              ? const Color(0xFF059669)
                              : const Color(0xFF2563EB),
                        ),
                      ),
                    ],
                  ),
                ),
                if (job.description.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    job.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF475569),
                      fontSize: 13.5,
                      height: 1.35,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Icon(
                      LucideIcons.map_pin,
                      size: 15,
                      color: Color(0xFF2563EB),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        addressText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF64748B),
                          fontSize: 13,
                        ),
                      ),
                    ),
                    if (dateStr.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Text(
                        dateStr,
                        style: const TextStyle(
                          color: Color(0xFF94A3B8),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
