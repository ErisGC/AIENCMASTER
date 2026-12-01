import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/ajustes/ajustes_app.dart';
import '../../core/models/domain.dart';
import '../../core/state/locator.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';
import '../../core/widgets/gem_widgets.dart';
import 'informes_en_curso.dart';

/// Informes por página.
const _pagina = 30;

// Filtros que se recuerdan entre una apertura de la app y la siguiente.
const _kTipo = 'aienc_informes_tipo';
const _kConDocumentos = 'aienc_informes_docs';
const _kIglesia = 'aienc_informes_iglesia';

/// El mismo orden que usa el servidor: período más reciente primero y, dentro
/// del mismo período, el último creado.
int _orden(Report a, Report b) {
  final p = b.periodStart.compareTo(a.periodStart);
  if (p != 0) return p;
  return b.createdAt.compareTo(a.createdAt);
}

/// Un informe tal como se pinta: del servidor o recién creado aquí.
class _Fila {
  _Fila(
    this.informe, {
    this.idLocal,
    this.creando = false,
    this.borrando = false,
    required this.marcaDocs,
  });

  final Report informe;

  /// Id provisional si salió de este teléfono en esta sesión.
  final String? idLocal;
  final bool creando;
  final bool borrando;

  /// Desde qué punto sumar los documentos subidos aquí (ver
  /// [InformesEnCurso.documentosDe]).
  final int marcaDocs;
}

/// Listado de informes. Agrupado por el mes del período y con la iglesia a
/// la vista, para que el principal ubique cada informe por fecha e iglesia.
///
/// Abre al instante con lo último que se vio (guardado en el teléfono) y se
/// pone al día por detrás, con el indicador de la esquina. Lo que se crea o se
/// elimina desde aquí se ve enseguida (ver [InformesEnCurso]).
class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  late final InformesEnCurso _s = InformesEnCurso.I;

  /// Lo que devolvió el servidor (o la memoria del teléfono) para el filtro
  /// que se ve. Lo creado o eliminado aquí se suma al pintar.
  List<Report> _items = [];
  int _total = 0;

  /// Filtro al que corresponden [_items] (null: todavía nada que mostrar).
  String? _claveMostrada;

  /// Si [_items] llegaron de verdad para [_claveMostrada] (del servidor o de
  /// la memoria del teléfono). Es false cuando ese filtro nunca cargó y solo
  /// se ve lo creado aquí: entonces una lista vacía no significa "no hay
  /// informes".
  bool _datosPropios = false;

  /// Marca de [InformesEnCurso] con la que se pidieron [_items].
  int _marcaDatos = -1;

  /// Se cambió de filtro y lo nuevo no está en el teléfono: lo anterior se
  /// atenúa mientras llega.
  bool _cambiandoFiltro = false;
  bool _loadingMore = false;
  bool _sinRed = false;
  String? _error;
  ReportType? _filterType;
  bool _soloConDocumentos = false;

  /// Solo para el principal: filtrar por iglesia (null = todas).
  String? _filterChurchId;
  List<Church> _churches = [];

  int _cargaVigente = 0;

  bool get _esPrincipal => Locator.authState.account?.isRoot ?? false;

  @override
  void initState() {
    super.initState();
    _s.addListener(_alMoverInformes);
    Locator.reports.cambios.addListener(_alCambiar);
    if (_esPrincipal) _cargarIglesias();
    _iniciar();
  }

  @override
  void dispose() {
    _s.removeListener(_alMoverInformes);
    Locator.reports.cambios.removeListener(_alCambiar);
    super.dispose();
  }

  /// Recupera los filtros de la última vez y carga.
  Future<void> _iniciar() async {
    try {
      final p = await SharedPreferences.getInstance();
      final t = p.getString(_kTipo);
      _filterType = t == null
          ? null
          : ReportType.values.where((e) => e.name == t).firstOrNull;
      _soloConDocumentos = p.getBool(_kConDocumentos) ?? false;
      if (_esPrincipal) _filterChurchId = p.getString(_kIglesia);
    } catch (_) {
      // Sin preferencias: se empieza sin filtros.
    }
    if (mounted) _load();
  }

  Future<void> _guardarFiltros() async {
    try {
      final p = await SharedPreferences.getInstance();
      final t = _filterType;
      t == null ? await p.remove(_kTipo) : await p.setString(_kTipo, t.name);
      await p.setBool(_kConDocumentos, _soloConDocumentos);
      final c = _filterChurchId;
      c == null ? await p.remove(_kIglesia) : await p.setString(_kIglesia, c);
    } catch (_) {
      // Si no se guardan, la próxima vez abre sin filtros.
    }
  }

  void _cargarIglesias() {
    void poner(List<Church> l) {
      if (mounted) setState(() => _churches = l);
    }

    Locator.churches
        .list(enCache: poner)
        .then((l) {
          poner(l);
          // La iglesia recordada ya no existe: se vuelve a "todas".
          final f = _filterChurchId;
          if (mounted && f != null && !l.any((c) => c.id == f)) {
            setState(() => _filterChurchId = null);
            _guardarFiltros();
            _load();
          }
        })
        .catchError((_) {});
  }

  void _alMoverInformes() {
    if (mounted) setState(() {});
  }

  /// Se creó o eliminó un informe: la lista se pone al día por detrás. Si ese
  /// refresco falla no avisa, porque taparía el aviso de la acción (por
  /// ejemplo, "No se guardó el informe… Revisar"), que es el que importa.
  void _alCambiar() {
    if (mounted) _load(avisar: false);
  }

  String? get _churchQuery =>
      _esPrincipal ? _filterChurchId : Locator.authState.activeChurchId;

  String get _clave =>
      '${_churchQuery ?? '*'}|${_filterType?.name ?? '*'}|$_soloConDocumentos';

  void _mostrar(ReportListResponse res, String clave, int marca) {
    _items = res.items.toList();
    _total = res.total;
    _claveMostrada = clave;
    _datosPropios = true;
    _marcaDatos = marca;
    _error = null;
  }

  /// Con [avisar] en false (refrescos que nadie pidió), un fallo no muestra
  /// aviso abajo; lo que se ve sigue igual.
  Future<void> _load({bool avisar = true}) async {
    // Puede llegar desde el botón de un aviso, que sobrevive a la pantalla.
    if (!mounted) return;
    final mia = ++_cargaVigente;
    final clave = _clave;
    final marca = _s.marca;
    final habiaDatos = _claveMostrada != null;
    setState(() {
      _error = null;
      _cambiandoFiltro = habiaDatos && _claveMostrada != clave;
    });
    try {
      final pedido = Locator.reports.list(
        churchId: _churchQuery,
        type: _filterType,
        withDocuments: _soloConDocumentos,
        limit: _pagina,
        enCache: (g) {
          // Lo guardado solo sirve si no se ve ya este filtro: un refresco no
          // debe pisar lo actual con algo más viejo.
          if (!mounted ||
              mia != _cargaVigente ||
              (_claveMostrada == clave && _datosPropios)) {
            return;
          }
          setState(() {
            _mostrar(g, clave, _s.marcaDeCarga('informes|$clave'));
            _cambiandoFiltro = false;
          });
        },
      );
      // Con algo en pantalla, la esquina avisa que se está actualizando.
      final res = habiaDatos
          ? await Sincronia.I.seguir(pedido, silencioso: true)
          : await pedido;
      if (!mounted || mia != _cargaVigente) return;
      _s.anotarCarga('informes|$clave', marca);
      setState(() {
        _mostrar(res, clave, marca);
        _sinRed = false;
      });
    } catch (e) {
      if (!mounted || mia != _cargaVigente) return;
      // Solo cuenta lo que de verdad llegó para este filtro: si nunca cargó,
      // la lista vacía de antes no es una respuesta y el error se sigue
      // mostrando (antes, al reintentar, decía "No hay informes").
      final hayDeEste = _claveMostrada == clave && _datosPropios;
      setState(() {
        if (hayDeEste) {
          // Se sigue viendo lo último que se supo.
          _sinRed = Sincronia.esDeRed(e);
        } else {
          // Lo que se ve es de otro filtro: no sirve como respuesta.
          _items = [];
          _total = 0;
          _claveMostrada = habiaDatos ? clave : null;
          _datosPropios = false;
          _error = Sincronia.motivoDe(e);
        }
      });
      if (avisar && hayDeEste && !Sincronia.esDeRed(e)) {
        Sincronia.I.avisarFallo(
          'No se pudo actualizar la lista de informes',
          e,
          accion: 'Reintentar',
          alAccion: () {
            if (mounted) _load();
          },
        );
      }
    } finally {
      if (mounted && mia == _cargaVigente) {
        setState(() => _cambiandoFiltro = false);
      }
    }
  }

  Future<void> _loadMore(int desde) async {
    if (!mounted || _loadingMore) return;
    final mia = _cargaVigente;
    setState(() => _loadingMore = true);
    try {
      final res = await Sincronia.I.seguir(
        Locator.reports.list(
          churchId: _churchQuery,
          type: _filterType,
          withDocuments: _soloConDocumentos,
          limit: _pagina,
          offset: desde,
        ),
        silencioso: true,
      );
      if (!mounted || mia != _cargaVigente) return;
      setState(() {
        final ids = _items.map((r) => r.id).toSet();
        _items = [..._items, ...res.items.where((r) => ids.add(r.id))];
        _total = res.total;
      });
    } catch (e) {
      // Antes el error quedaba guardado sin mostrarse nunca.
      if (mounted && mia == _cargaVigente) {
        Sincronia.I.avisarFallo(
          'No se pudieron cargar más informes',
          e,
          accion: 'Reintentar',
          alAccion: () {
            if (mounted) _loadMore(desde);
          },
        );
      }
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  /// ¿Un informe creado aquí entra en el filtro que se ve?
  bool _coincide(Report r, {required bool conDocumentos}) {
    final iglesia = _churchQuery;
    if (iglesia != null && r.churchId != iglesia) return false;
    if (_filterType != null && r.reportType != _filterType) return false;
    if (_soloConDocumentos && !conDocumentos) return false;
    return true;
  }

  /// Lo que se ve: lo del servidor sin lo eliminado aquí, más lo creado aquí
  /// que todavía no trae. Calcula también desde dónde pedir la página
  /// siguiente (lo sumado o quitado corre las posiciones del servidor).
  ({List<_Fila> filas, int restantes, int desde}) _vista() {
    final filas = <_Fila>[];
    final ids = <String>{};
    var quitados = 0;
    for (final r in _items) {
      if (_s.informeQuitado(r.id)) {
        quitados++;
        continue;
      }
      if (!ids.add(r.id)) continue;
      filas.add(
        _Fila(
          r,
          idLocal: _s.porInforme(r.id)?.idLocal,
          borrando: _s.informeBorrando(r.id),
          marcaDocs: _marcaDatos,
        ),
      );
    }
    final ultimo = _items.isEmpty ? null : _items.last;
    final hayMas = _items.length < _total;
    var dentro = 0;
    for (final c in _s.creaciones) {
      final r = c.vista;
      final conDocs =
          c.documentos.isNotEmpty || _s.documentosDe(r, -1).isNotEmpty;
      if (!_coincide(r, conDocumentos: conDocs)) continue;
      if (c.creando) {
        filas.add(_Fila(r, idLocal: c.idLocal, creando: true, marcaDocs: -1));
        continue;
      }
      if (c.marca <= _marcaDatos ||
          ids.contains(r.id) ||
          _s.informeQuitado(r.id)) {
        continue;
      }
      ids.add(r.id);
      filas.add(
        _Fila(
          r,
          idLocal: c.idLocal,
          borrando: _s.informeBorrando(r.id),
          marcaDocs: -1,
        ),
      );
      if (!hayMas || ultimo == null || _orden(r, ultimo) < 0) dentro++;
    }
    filas.sort((a, b) => _orden(a.informe, b.informe));
    return (
      filas: filas,
      restantes: _total - _items.length,
      desde: _items.length - quitados + dentro,
    );
  }

  /// Puede eliminarlo el principal o quien tenga el permiso de enviar
  /// informes de esa iglesia (el servidor lo confirma).
  bool _puedeEliminar(Report r) {
    final a = Locator.authState.account;
    if (a == null) return false;
    if (a.isRoot) return true;
    return a.churchAssignments.any(
      (c) =>
          c.churchId == r.churchId &&
          c.permissions.contains(ChurchPermission.SUBMIT_REPORTS),
    );
  }

  void _abrirDetalle(_Fila f) {
    Ajustes.I.tocar();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: GemPalette.surfaceElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => _ReportDetailSheet(
        report: f.informe,
        idLocal: f.creando ? f.idLocal : null,
        marcaDocs: f.marcaDocs,
        puedeEliminar: _puedeEliminar(f.informe),
      ),
    );
  }

  void _cambiarFiltro(VoidCallback cambio) {
    setState(cambio);
    _guardarFiltros();
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final v = _vista();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const GemSectionHeader(eyebrow: 'Finanzas', title: 'Informes'),
        if (_esPrincipal)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: DropdownButtonFormField<String?>(
              initialValue: _filterChurchId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Iglesia',
                isDense: true,
              ),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('Todas las iglesias'),
                ),
                for (final c in _churches)
                  DropdownMenuItem<String?>(
                    value: c.id,
                    child: Text('${c.name} — ${c.city}'),
                  ),
                if (_filterChurchId != null &&
                    !_churches.any((c) => c.id == _filterChurchId))
                  DropdownMenuItem<String?>(
                    value: _filterChurchId,
                    child: const Text('La iglesia elegida'),
                  ),
              ],
              onChanged: (v) => _cambiarFiltro(() => _filterChurchId = v),
            ),
          ),
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              _pill(
                'Con documentos',
                _soloConDocumentos,
                () => _soloConDocumentos = !_soloConDocumentos,
              ),
              _typePill(null, 'Todos'),
              for (final t in ReportType.values)
                _typePill(t, reportTypeLabels[t] ?? t.name),
            ],
          ),
        ),
        const SizedBox(height: 4),
        if (_sinRed && _claveMostrada != null) const AvisoSinConexion(),
        Expanded(child: _cuerpo(v)),
      ],
    );
  }

  Widget _cuerpo(({List<_Fila> filas, int restantes, int desde}) v) {
    if (_claveMostrada == null) {
      if (_error != null) {
        return GemListMessage(message: _error!, isError: true, onRetry: _load);
      }
      return const Esqueleto(conAvatar: false, alto: 92);
    }
    Widget lista;
    if (v.filas.isEmpty) {
      if (_error != null) {
        lista = GemListMessage(message: _error!, isError: true, onRetry: _load);
      } else if (!_datosPropios) {
        // Se reintenta un filtro que nunca cargó: todavía no se sabe si está
        // vacío.
        lista = const Esqueleto(conAvatar: false, alto: 92);
      } else {
        lista = GemListMessage(
          icon: Icons.assignment_outlined,
          onRetry: _load,
          message:
              'No hay informes para este filtro. Usa el botón "Nuevo informe" para crear el primero.',
        );
      }
    } else {
      lista = RefreshIndicator(onRefresh: _load, child: _lista(v));
      if (_error != null) {
        // Solo se ve lo creado aquí: el resto del filtro no cargó.
        lista = Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: GemErrorBanner(message: _error!),
            ),
            Expanded(child: lista),
          ],
        );
      }
    }
    return AnimatedOpacity(
      opacity: _cambiandoFiltro ? 0.45 : 1,
      duration: duracionSuave(context, 160),
      child: IgnorePointer(ignoring: _cambiandoFiltro, child: lista),
    );
  }

  Widget _lista(({List<_Fila> filas, int restantes, int desde}) v) {
    // Encabezados de mes intercalados con los informes.
    final filas = <Object>[];
    String? mes;
    for (final f in v.filas) {
      final m = mesDelPeriodoInforme(f.informe.periodStart);
      // Lo que se está eliminando se pliega bajo el mes anterior: un mes
      // que se queda sin informes no deja su encabezado solo.
      if (m != mes && !f.borrando) {
        filas.add(m);
        mes = m;
      }
      filas.add(f);
    }
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
      itemCount: filas.length + 1,
      itemBuilder: (_, i) {
        if (i == filas.length) {
          return v.restantes > 0
              ? Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Center(
                    child: OutlinedButton(
                      onPressed: _loadingMore ? null : () => _loadMore(v.desde),
                      child: Text(
                        _loadingMore
                            ? 'Cargando…'
                            : 'Cargar más (${v.restantes} restantes)',
                      ),
                    ),
                  ),
                )
              : const SizedBox.shrink();
        }
        final fila = filas[i];
        if (fila is String) {
          return Padding(
            key: ValueKey('mes-$fila'),
            padding: EdgeInsets.only(top: i == 0 ? 0 : 14, bottom: 8),
            child: Text(
              fila,
              style: TextStyle(
                color: GemPalette.textPrimary,
                fontWeight: FontWeight.w800,
                fontSize: 15,
              ),
            ),
          );
        }
        final f = fila as _Fila;
        final r = f.informe;
        final docs = _s.documentosDe(r, f.marcaDocs);
        final pendientes = _s.pendientesDe(f.idLocal ?? r.id);
        final tile = Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: _ReportTile(
            report: r,
            creando: f.creando,
            documentos: docs.where((d) => !d.borrando).length,
            // Mientras el informe se guarda, sus documentos esperan turno.
            subiendo: pendientes.where((p) => p.subiendo || f.creando).length,
            sinSubir: pendientes.where((p) => p.fallo).length,
            onTap: f.borrando ? null : () => _abrirDetalle(f),
          ),
        );
        return KeyedSubtree(
          // Lo creado aquí conserva su lugar al confirmarse.
          key: ValueKey(f.idLocal ?? r.id),
          child: MarcaPendiente(
            pendiente: f.creando,
            borrando: f.borrando,
            child: f.creando ? AparecerSuave(child: tile) : tile,
          ),
        );
      },
    );
  }

  Widget _pill(String label, bool selected, VoidCallback cambio) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Center(
        child: GemPill(
          label: label,
          selected: selected,
          onTap: () => _cambiarFiltro(cambio),
        ),
      ),
    );
  }

  Widget _typePill(ReportType? t, String label) =>
      _pill(label, _filterType == t, () => _filterType = t);
}

Color _colorFor(ReportType t) => switch (t) {
  ReportType.OFFERINGS => GemPalette.emerald,
  ReportType.EXPENSES => GemPalette.ruby,
  ReportType.ATTENDANCE => GemPalette.sapphire,
  ReportType.EVENT => GemPalette.topaz,
  ReportType.REQUEST => GemPalette.amethyst,
  ReportType.OTHER => GemPalette.textMuted,
};

String? _describe(Report report) {
  if (report.documentOnly) return null;
  final d = report.data;
  final cop = NumberFormat.currency(
    locale: 'es-CO',
    symbol: r'$',
    decimalDigits: 0,
  );
  switch (report.reportType) {
    case ReportType.OFFERINGS:
      final v = d['totalCop'];
      return v != null ? cop.format(v) : null;
    case ReportType.EXPENSES:
      final v = d['totalCop'];
      final cat = d['category'] as String?;
      final amount = v != null ? cop.format(v) : null;
      final catLabel = cat != null
          ? expenseCategoryLabels[ExpenseCategory.values.firstWhere(
              (e) => e.name == cat,
              orElse: () => ExpenseCategory.OTHER,
            )]
          : null;
      return [catLabel, amount].whereType<String>().join(' · ');
    case ReportType.ATTENDANCE:
      final count = d['count'];
      final scope = d['scope'] == 'session' ? 'culto' : 'mensual';
      return count != null ? '$count asistentes ($scope)' : null;
    case ReportType.EVENT:
      return d['name'] as String?;
    case ReportType.REQUEST:
      final st = d['status'] as String?;
      final subj = d['subject'] as String?;
      final stLabel = st != null
          ? requestStatusLabels[RequestStatus.values.firstWhere(
              (e) => e.name == st,
              orElse: () => RequestStatus.PENDING,
            )]
          : null;
      return [subj, stLabel].whereType<String>().join(' · ');
    case ReportType.OTHER:
      final ft = d['freeText'] as String?;
      if (ft == null) return null;
      return ft.length > 80 ? '${ft.substring(0, 80)}…' : ft;
  }
}

/// "1 documento", "3 documentos".
String _documentos(int n) => n == 1 ? '1 documento' : '$n documentos';

class _ReportTile extends StatelessWidget {
  final Report report;
  final bool creando;
  final int documentos;
  final int subiendo;
  final int sinSubir;
  final VoidCallback? onTap;

  const _ReportTile({
    required this.report,
    required this.creando,
    required this.documentos,
    required this.subiendo,
    required this.sinSubir,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final resumen = _describe(report);
    return GemCard(
      padding: const EdgeInsets.all(14),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              GemBadge(
                label:
                    reportTypeLabels[report.reportType] ??
                    report.reportType.name,
                color: _colorFor(report.reportType),
              ),
              if (report.churchName != null)
                GemBadge(
                  label: report.churchName!,
                  color: GemPalette.textPrimary,
                ),
              if (report.documentOnly)
                GemBadge(
                  label: 'Documento',
                  color: GemPalette.sapphire,
                  icon: Icons.description_outlined,
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            report.title,
            style: Theme.of(context).textTheme.titleMedium,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (resumen != null && resumen.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              resumen,
              style: TextStyle(
                color: GemPalette.textMuted,
                fontSize: 13,
                height: 1.4,
              ),
            ),
          ],
          const SizedBox(height: 6),
          Text(
            formatPeriodoInforme(report.periodStart, report.periodEnd),
            style: TextStyle(color: GemPalette.textMuted, fontSize: 12),
          ),
          if (creando) ...[
            const SizedBox(height: 6),
            _estado(Icons.schedule_rounded, 'Guardando…', GemPalette.textMuted),
          ],
          if (documentos > 0) ...[
            const SizedBox(height: 6),
            _estado(
              Icons.attach_file,
              _documentos(documentos),
              GemPalette.emerald,
            ),
          ],
          if (subiendo > 0) ...[
            const SizedBox(height: 6),
            _estado(
              Icons.cloud_upload_outlined,
              subiendo == 1
                  ? 'Subiendo 1 documento…'
                  : 'Subiendo $subiendo documentos…',
              GemPalette.textMuted,
            ),
          ],
          if (sinSubir > 0) ...[
            const SizedBox(height: 6),
            _estado(
              Icons.error_outline,
              '${_documentos(sinSubir)} sin subir. Toca para reintentar.',
              GemPalette.danger,
            ),
          ],
        ],
      ),
    );
  }

  Widget _estado(IconData icono, String texto, Color color) => Row(
    children: [
      Icon(icono, size: 15, color: color),
      const SizedBox(width: 4),
      Flexible(
        child: Text(
          texto,
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w600,
            fontSize: 12,
          ),
        ),
      ),
    ],
  );
}

/// Detalle de un informe con sus documentos.
///
/// Quitar un documento o eliminar el informe se ve al instante; si el
/// servidor no lo permite, vuelve a su lugar y el aviso de abajo lo explica.
class _ReportDetailSheet extends StatefulWidget {
  final Report report;

  /// Id provisional si el informe todavía se está guardando.
  final String? idLocal;
  final int marcaDocs;
  final bool puedeEliminar;

  const _ReportDetailSheet({
    required this.report,
    this.idLocal,
    required this.marcaDocs,
    required this.puedeEliminar,
  });

  @override
  State<_ReportDetailSheet> createState() => _ReportDetailSheetState();
}

class _ReportDetailSheetState extends State<_ReportDetailSheet> {
  late final InformesEnCurso _s = InformesEnCurso.I;

  /// Documento cuyo enlace se está pidiendo.
  String? _abriendo;
  String? _error;

  @override
  void initState() {
    super.initState();
    _s.addListener(_alMover);
  }

  @override
  void dispose() {
    _s.removeListener(_alMover);
    super.dispose();
  }

  void _alMover() {
    if (!mounted) return;
    final local = widget.idLocal;
    final noSeGuardo = local != null && _s.porIdLocal(local) == null;
    // Entregado como documento, se retira si su documento no sube.
    final retirado = _s.informeBorrando(_r.id) || _s.informeQuitado(_r.id);
    if (noSeGuardo || retirado) {
      // La hoja se cierra y el aviso de abajo explica.
      if (ModalRoute.of(context)?.isCurrent ?? false) {
        Navigator.of(context).pop();
      }
      return;
    }
    setState(() {});
  }

  /// La creación de este informe, si salió de este teléfono en esta sesión.
  InformeEnCurso? get _creacion {
    final local = widget.idLocal;
    if (local != null) return _s.porIdLocal(local);
    return _s.porInforme(widget.report.id);
  }

  /// Mientras se guarda, el provisional; luego, el del servidor.
  Report get _r {
    final c = _creacion;
    if (widget.idLocal != null && c != null) return c.vista;
    return widget.report;
  }

  int get _marca => widget.idLocal != null && _creacion?.creado != null
      ? -1
      : widget.marcaDocs;

  Future<void> _abrir(ReportDocument d) async {
    if (_abriendo != null) return;
    Ajustes.I.tocar();
    setState(() {
      _abriendo = d.id;
      _error = null;
    });
    try {
      // El enlace es privado y vence en minutos: siempre se pide al abrir.
      final url = await Sincronia.I.seguir(
        Locator.reports.documentUrl(_r.id, d.id),
      );
      final ok = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!ok && mounted) {
        setState(() => _error = 'No se pudo abrir el documento.');
      }
    } catch (e) {
      if (mounted) setState(() => _error = Sincronia.motivoDe(e));
    } finally {
      if (mounted) setState(() => _abriendo = null);
    }
  }

  Future<void> _quitar(ReportDocument d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Quitar documento'),
        content: Text(
          '¿Quitar «${d.fileName}» de este informe? El archivo se elimina y no se puede recuperar.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Quitar', style: TextStyle(color: GemPalette.danger)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _error = null);
    _s.quitarDocumento(_r, d);
  }

  Future<void> _descartar(InformeEnCurso c, DocumentoEnCurso p) async {
    final vacio = _s.descartarDocumento(c, p);
    if (!vacio || !mounted) return;
    // Entregado como documento y sin ninguno, el informe queda vacío.
    final eliminar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('El informe quedó sin documento'),
        content: const Text(
          'Se entregó como documento y no tiene ninguno. ¿Lo eliminas para '
          'volver a crearlo cuando tengas el archivo?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Dejarlo'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Eliminar', style: TextStyle(color: GemPalette.danger)),
          ),
        ],
      ),
    );
    if (eliminar != true || !mounted) return;
    final r = _r;
    Navigator.of(context).pop();
    _s.eliminarInforme(r);
  }

  Future<void> _eliminar() async {
    final r = _r;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar informe'),
        content: Text(
          '¿Eliminar «${r.title}»? También se eliminan sus documentos y no se '
          'puede deshacer.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Eliminar', style: TextStyle(color: GemPalette.danger)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // La hoja se cierra y el informe se pliega en la lista.
    Navigator.of(context).pop();
    _s.eliminarInforme(r);
  }

  Widget _fila({
    required Widget insignia,
    required String titulo,
    required String detalle,
    Color? colorDetalle,
    required List<Widget> acciones,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: GemPalette.chip,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: GemPalette.borderSoft),
      ),
      child: Row(
        children: [
          insignia,
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  titulo,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  detalle,
                  style: TextStyle(
                    color: colorDetalle ?? GemPalette.textMuted,
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
          ...acciones,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    final c = _creacion;
    final creando = widget.idLocal != null && (c?.creando ?? true);
    final resumen = _describe(r);
    final docs = creando
        ? const <({ReportDocument doc, bool borrando})>[]
        : _s.documentosDe(r, _marca);
    final pendientes = c?.documentos ?? const <DocumentoEnCurso>[];
    final hayDocs = docs.any((d) => !d.borrando) || pendientes.isNotEmpty;
    final subiendoAlgo = pendientes.any((p) => p.subiendo);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  GemBadge(
                    label: reportTypeLabels[r.reportType] ?? r.reportType.name,
                    color: _colorFor(r.reportType),
                  ),
                  if (r.churchName != null)
                    GemBadge(
                      label: r.churchName!,
                      color: GemPalette.textPrimary,
                    ),
                  if (r.documentOnly)
                    GemBadge(
                      label: 'Entregado como documento',
                      color: GemPalette.sapphire,
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(r.title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 6),
              Text(
                'Período: ${formatPeriodoInforme(r.periodStart, r.periodEnd)}',
                style: TextStyle(color: GemPalette.textMuted),
              ),
              Text(
                creando ? 'Guardando…' : 'Creado por ${r.createdByDisplayName}',
                style: TextStyle(color: GemPalette.textMuted),
              ),
              if (resumen != null && resumen.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(resumen),
              ],
              if (r.notes.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(r.notes, style: TextStyle(color: GemPalette.textMuted)),
              ],
              const SizedBox(height: 16),
              Text(
                hayDocs ? 'Documentos' : 'Sin documentos',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(
                'Solo los ven el administrador principal y quien los subió.',
                style: TextStyle(color: GemPalette.textMuted, fontSize: 12),
              ),
              const SizedBox(height: 8),
              for (final (:doc, :borrando) in docs)
                MarcaPendiente(
                  key: ValueKey('doc-${doc.id}'),
                  borrando: borrando,
                  child: _fila(
                    insignia: GemBadge(
                      label: doc.kindLabel,
                      color: GemPalette.emerald,
                    ),
                    titulo: doc.fileName,
                    detalle:
                        '${formatBytes(doc.sizeBytes)} · ${doc.uploadedByDisplayName}, '
                        '${DateFormat('d MMM yyyy', 'es').format(doc.createdAt)}',
                    acciones: [
                      if (_abriendo == doc.id)
                        const Padding(
                          padding: EdgeInsets.all(15),
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      else
                        IconButton(
                          tooltip: 'Abrir',
                          icon: const Icon(Icons.open_in_new, size: 20),
                          onPressed: () => _abrir(doc),
                        ),
                      IconButton(
                        tooltip: 'Quitar',
                        icon: Icon(
                          Icons.delete_outline,
                          size: 20,
                          color: GemPalette.danger,
                        ),
                        onPressed: borrando ? null : () => _quitar(doc),
                      ),
                    ],
                  ),
                ),
              for (final p in pendientes)
                MarcaPendiente(
                  key: ValueKey(
                    'pendiente-${p.archivo.path}-${p.archivo.name}',
                  ),
                  pendiente: p.subiendo || creando,
                  child: _fila(
                    insignia: Icon(
                      p.fallo
                          ? Icons.error_outline
                          : Icons.cloud_upload_outlined,
                      size: 22,
                      color: p.fallo ? GemPalette.danger : GemPalette.textMuted,
                    ),
                    titulo: p.archivo.name,
                    detalle: p.fallo
                        ? 'No se subió. ${p.motivo}'
                        : creando
                        ? 'Se sube al guardar el informe'
                        : 'Subiendo…',
                    colorDetalle: p.fallo ? GemPalette.danger : null,
                    acciones: [
                      if (p.fallo && c != null) ...[
                        IconButton(
                          tooltip: 'Reintentar',
                          icon: const Icon(Icons.refresh_rounded, size: 20),
                          onPressed: () => _s.reintentarDocumento(c, p),
                        ),
                        IconButton(
                          tooltip: 'Descartar',
                          icon: const Icon(Icons.close, size: 20),
                          onPressed: () => _descartar(c, p),
                        ),
                      ],
                    ],
                  ),
                ),
              if (_error != null) ...[
                const SizedBox(height: 4),
                GemErrorBanner(message: _error!),
              ],
              if (widget.puedeEliminar && !creando && !subiendoAlgo) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: GemPalette.danger,
                    ),
                    onPressed: _eliminar,
                    icon: const Icon(Icons.delete_outline, size: 20),
                    label: const Text('Eliminar informe'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
