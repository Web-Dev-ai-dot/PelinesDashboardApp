import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/l10n/admin_localizations.dart';
import '../../locations/providers/locations_providers.dart';
import '../../printing/application/print_eligibility.dart';
import '../../printing/application/print_order_service.dart';
import '../../printing/models/print_job.dart';
import '../../printing/providers/printing_providers.dart';
import '../models/order_models.dart';
import '../providers/orders_providers.dart';

/// Requests the idempotent initial job or, on detail and operational cards,
/// a separately confirmed copy of an existing job.
class TodoPrintAction extends ConsumerStatefulWidget {
  const TodoPrintAction({
    required this.order,
    this.allowReprint = false,
    super.key,
  });
  final bool allowReprint;
  final OrderSummary order;

  @override
  ConsumerState<TodoPrintAction> createState() => _TodoPrintActionState();
}

class _TodoPrintActionState extends ConsumerState<TodoPrintAction> {
  bool _busy = false;
  PrintJob? _job;
  String? _error;

  Future<void> _print(PrintJob? previous) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final runtime = await ref.read(printingRuntimeProvider.future);
      if (!mounted) return;
      final summary = widget.order;
      final scope = widget.allowReprint
          ? runtime.manualPrintScope(summary.locationId)
          : null;
      bool isCurrent() =>
          mounted &&
          widget.order.id == summary.id &&
          ref.read(currentLocationProvider).value?.id == summary.locationId &&
          !ref.read(orderMutationProvider(summary.id)).isBusy &&
          (!widget.allowReprint ||
              (scope != null &&
                  scope == runtime.manualPrintScope(summary.locationId)));
      if (!isCurrent() ||
          (previous != null && previous.accountId != scope?.accountId)) {
        throw const PrintRequestException(
          'Printing account or location changed.',
        );
      }
      final copy = previous?.status.allowsExplicitCopy == true;
      if (copy && !await _confirmCopy(previous!)) return;
      if (!isCurrent()) return;
      final order = await ref
          .read(ordersRepositoryProvider)
          .getOrderById(summary.id);
      if (!isCurrent() ||
          order.id != summary.id ||
          order.locationId != summary.locationId) {
        return;
      }
      if (previous?.status == PrintJobStatus.failedBeforeSend) {
        final config = await runtime.settings.read(order.locationId);
        final eligible = previous!.purpose == PrintPurpose.initial
            ? PrintEligibility.initial(order, config)
            : PrintEligibility.reprint(order, config);
        if (!eligible ||
            !config.isValid ||
            config.printerId != previous.printerId) {
          throw const PrintRequestException(
            'Selected printer is not available.',
          );
        }
        await runtime.queue.retry(previous.id, isCurrent: isCurrent);
        return;
      }
      final job = copy
          ? await runtime.service.queueReprint(
              order,
              previous: previous!,
              isCurrent: isCurrent,
            )
          : await runtime.service.queueInitialPrint(order);
      if (isCurrent() && (scope == null || job.accountId == scope.accountId)) {
        setState(() => _job = job);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirmCopy(PrintJob job) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(tr(context, 'Reprint ticket')),
            content: Text(
              tr(
                context,
                job.status == PrintJobStatus.unknown
                    ? 'The previous ticket may have printed. Check the paper before sending another copy.'
                    : 'Send another copy of this ticket to the printer?',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(tr(context, 'Cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(tr(context, 'Reprint ticket')),
              ),
            ],
          ),
        ) ==
        true;
  }

  @override
  Widget build(BuildContext context) {
    final mutation = ref.watch(orderMutationProvider(widget.order.id));
    final jobs = widget.allowReprint || _job != null
        ? ref.watch(printJobsProvider(widget.order.locationId))
        : null;
    PrintJob? job;
    if (widget.allowReprint) {
      final runtime = ref.watch(printingRuntimeProvider).asData?.value;
      final scope = runtime?.manualPrintScope(
        widget.order.locationId,
        requireActive: false,
      );
      bool matches(PrintJob entry) =>
          scope != null &&
          entry.accountId == scope.accountId &&
          entry.orderId == widget.order.id &&
          entry.locationId == widget.order.locationId &&
          entry.purpose != PrintPurpose.test;
      job = jobs?.value?.where(matches).lastOrNull;
      final requested = _job;
      if (job == null && requested != null && matches(requested)) {
        job = requested;
      }
    } else {
      job = jobs?.value?.where((j) => j.id == _job?.id).firstOrNull ?? _job;
    }
    final eligible =
        widget.order.paymentStatus.isOperationallyPaid &&
        {
          OrderStatus.confirmed,
          OrderStatus.preparing,
          OrderStatus.ready,
        }.contains(widget.order.status);
    final copy = widget.allowReprint && job?.status.allowsExplicitCopy == true;
    final retry =
        widget.allowReprint && job?.status == PrintJobStatus.failedBeforeSend;
    final label = _busy
        ? 'Sending'
        : copy
        ? 'Reprint ticket'
        : retry
        ? 'Retry'
        : 'Print ticket';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          key: Key('todo-print-${widget.order.id}'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed:
              _busy ||
                  mutation.isBusy ||
                  !eligible ||
                  (job != null && !copy && !retry)
              ? null
              : () => _print(job),
          icon: const Icon(Icons.print_outlined),
          label: Text(tr(context, label)),
        ),
        if (_error != null)
          Text(
            tr(context, _error!),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (job != null) ...[
          if (job.printerId == 'fake')
            Text(tr(context, 'Simulation only. No physical ticket.')),
          Text(
            tr(context, switch (job.status) {
              PrintJobStatus.queued => 'Queued',
              PrintJobStatus.sending => 'Sending',
              PrintJobStatus.submitted =>
                'Submitted (not physical confirmation)',
              PrintJobStatus.confirmed => 'Confirmed (simulated)',
              PrintJobStatus.failedBeforeSend => 'Failed before send',
              PrintJobStatus.unknown => 'Unknown',
              PrintJobStatus.cancelled => 'Cancelled',
            }),
          ),
          if (job.lastError != null) Text(tr(context, job.lastError!)),
          Text(tr(context, 'Review print jobs in Printer Settings.')),
        ],
        if (jobs?.hasError == true)
          Text(tr(context, 'Print result could not be recorded.')),
      ],
    );
  }
}
