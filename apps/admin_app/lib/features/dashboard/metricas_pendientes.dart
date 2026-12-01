import '../../core/models/domain.dart';
import '../reports/informes_en_curso.dart' show MovimientoInforme;

/// Suma a unas métricas traídas del servidor los informes creados o
/// eliminados desde este teléfono que todavía no incluyen, para que las
/// cifras cambien al instante. Es solo para mostrar: en cuanto llegan las
/// métricas nuevas, mandan ellas.
///
/// Sigue las mismas reglas del servidor (`metricsTimeline`): cuenta el
/// informe si su iglesia está en el filtro y si el día de inicio del período
/// cae entre [desde] y [hasta]; lo agrupa por el mes de ese día (en UTC).
MetricsTimeline ajustarMetricas(
  MetricsTimeline base,
  List<MovimientoInforme> movimientos, {
  required String? iglesiaId,
  required DateTime desde,
  required DateTime hasta,
}) {
  if (movimientos.isEmpty) return base;
  final ofrendas = _aMapa(base.offerings);
  final egresos = _aMapa(base.expenses);
  final asistencia = _aMapa(base.attendance);
  final porIglesia = {for (final c in base.byChurch) c.churchId: c};
  var cambio = false;

  for (final (:informe, :signo) in movimientos) {
    if (!entraEnMetricas(
      informe,
      iglesiaId: iglesiaId,
      desde: desde,
      hasta: hasta,
    )) {
      continue;
    }
    final valor = _valor(informe)!;
    final p = informe.periodStart.toUtc();
    final mes =
        '${p.year.toString().padLeft(4, '0')}-${p.month.toString().padLeft(2, '0')}';
    final destino = switch (informe.reportType) {
      ReportType.OFFERINGS => ofrendas,
      ReportType.EXPENSES => egresos,
      ReportType.ATTENDANCE => asistencia,
      _ => null,
    };
    if (destino == null) continue;
    destino[mes] = (destino[mes] ?? 0) + signo * valor;
    final c = porIglesia[informe.churchId];
    porIglesia[informe.churchId] = MetricsByChurch(
      churchId: informe.churchId,
      offerings:
          (c?.offerings ?? 0) +
          (informe.reportType == ReportType.OFFERINGS ? signo * valor : 0),
      expenses:
          (c?.expenses ?? 0) +
          (informe.reportType == ReportType.EXPENSES ? signo * valor : 0),
      attendance:
          (c?.attendance ?? 0) +
          (informe.reportType == ReportType.ATTENDANCE
              ? (signo * valor).round()
              : 0),
    );
    cambio = true;
  }
  if (!cambio) return base;
  return MetricsTimeline(
    offerings: _aLista(ofrendas),
    expenses: _aLista(egresos),
    attendance: _aLista(asistencia),
    byChurch: porIglesia.values.toList(),
  );
}

/// ¿El informe cuenta en unas métricas con este filtro? (misma regla que
/// [ajustarMetricas]).
bool entraEnMetricas(
  Report r, {
  required String? iglesiaId,
  required DateTime desde,
  required DateTime hasta,
}) {
  if (iglesiaId != null && r.churchId != iglesiaId) return false;
  if (_valor(r) == null) return false;
  final p = r.periodStart.toUtc();
  final dia = DateTime.utc(p.year, p.month, p.day);
  return !dia.isBefore(DateTime.utc(desde.year, desde.month, desde.day)) &&
      !dia.isAfter(DateTime.utc(hasta.year, hasta.month, hasta.day));
}

/// Lo que suma un informe en las métricas, o null si no suma nada.
double? _valor(Report r) {
  final clave = switch (r.reportType) {
    ReportType.OFFERINGS || ReportType.EXPENSES => 'totalCop',
    ReportType.ATTENDANCE => 'count',
    _ => null,
  };
  if (clave == null) return null;
  final v = r.data[clave];
  if (v == null) return null;
  if (v is num) return v.toDouble();
  return double.tryParse('$v') ?? 0;
}

Map<String, double> _aMapa(List<TimelinePoint> puntos) => {
  for (final p in puntos) p.month: p.total,
};

List<TimelinePoint> _aLista(Map<String, double> mapa) {
  final meses = mapa.keys.toList()..sort();
  return [
    for (final m in meses)
      // Un mes que quedó en cero por una eliminación sale del gráfico.
      if (mapa[m]!.abs() > 0.0001) TimelinePoint(month: m, total: mapa[m]!),
  ];
}
