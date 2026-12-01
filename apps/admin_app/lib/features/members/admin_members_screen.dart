import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/theme/gem_palette.dart';

/// Gestión de hermanos desde el teléfono (modo administrador): solicitudes,
/// oración urgente, denuncias y códigos. Es lo mismo que la página "Hermanos"
/// del panel web, para los pastores que solo usan el celular.
class AdminMembersScreen extends StatefulWidget {
  const AdminMembersScreen({super.key});

  @override
  State<AdminMembersScreen> createState() => _AdminMembersScreenState();
}

class _AdminMembersScreenState extends State<AdminMembersScreen> with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 4, vsync: this);
  Map<String, dynamic>? _resumen;

  @override
  void initState() {
    super.initState();
    _cargarResumen();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _cargarResumen() async {
    try {
      final r = await ApiClient.I.getJson<Map<String, dynamic>>('/admin/members/summary');
      if (mounted) setState(() => _resumen = r);
    } catch (_) {}
  }

  Tab _tab(String t, String clave) {
    final n = (_resumen?[clave] as num?)?.toInt() ?? 0;
    return Tab(child: Row(mainAxisSize: MainAxisSize.min, children: [
      Text(t),
      if (n > 0) ...[const SizedBox(width: 6), Badge(label: Text('$n'))],
    ]));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Hermanos'),
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            _tab('Solicitudes', 'pending'),
            _tab('Oración urgente', 'urgent'),
            _tab('Denuncias', 'reports'),
            const Tab(text: 'Códigos'),
          ],
        ),
      ),
      body: TabBarView(controller: _tabs, children: [
        _Lista(
          ruta: '/admin/members?status=PENDING',
          vacio: 'No hay solicitudes pendientes.',
          alCambiar: _cargarResumen,
          item: (m, recargar) => ListTile(
            title: Text(m['displayName'] as String? ?? ''),
            subtitle: Text('${m['email']} · ${m['churchName']}${m['phone'] != null ? ' · ${m['phone']}' : ''}'),
            trailing: Wrap(spacing: 4, children: [
              IconButton(
                tooltip: 'Rechazar',
                icon: Icon(Icons.close_rounded, color: GemPalette.danger),
                onPressed: () => _accion(context, '/admin/members/${m['id']}/decision', {'action': 'reject'}, 'Solicitud rechazada.', recargar),
              ),
              IconButton.filled(
                tooltip: 'Aprobar',
                icon: const Icon(Icons.check_rounded),
                onPressed: () => _accion(context, '/admin/members/${m['id']}/decision', {'action': 'approve'}, '${m['displayName']} ya puede entrar.', recargar),
              ),
            ]),
          ),
        ),
        _Lista(
          ruta: '/admin/members/urgent',
          vacio: 'Nadie está pidiendo urgencia ahora.',
          alCambiar: _cargarResumen,
          item: (p, recargar) => Card(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${p['authorName']} · ${p['churchName']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Text(p['body'] as String? ?? ''),
                const SizedBox(height: 10),
                Wrap(spacing: 8, children: [
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: GemPalette.ruby),
                    onPressed: () => _accion(context, '/admin/members/posts/${p['id']}/urgent', {'approve': true}, 'Marcada como urgente. Se avisó a los hermanos.', recargar),
                    child: const Text('Marcar urgente'),
                  ),
                  OutlinedButton(
                    onPressed: () => _accion(context, '/admin/members/posts/${p['id']}/urgent', {'approve': false}, 'Queda como un motivo más.', recargar),
                    child: const Text('Dejar como motivo'),
                  ),
                ]),
              ]),
            ),
          ),
        ),
        _Lista(
          ruta: '/admin/members/reports',
          vacio: 'No hay denuncias abiertas.',
          alCambiar: _cargarResumen,
          item: (r, recargar) {
            final t = (r['target'] as Map?)?.cast<String, dynamic>();
            final ocultable = r['targetType'] == 'POST' || r['targetType'] == 'COMMENT';
            return Card(
              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${r['reporterName']} denunció · ${r['reason']} · ${r['churchName']}', style: TextStyle(color: GemPalette.textMuted, fontSize: 13)),
                  if (t?['authorName'] != null) ...[
                    const SizedBox(height: 6),
                    Text('${t!['authorName']}: ${t['body'] ?? ''}'),
                  ],
                  if (r['evidence'] != null) ...[
                    const SizedBox(height: 6),
                    Text('Lo que mostró quien denunció: ${r['evidence']}'),
                  ],
                  const SizedBox(height: 10),
                  Wrap(spacing: 8, runSpacing: 6, children: [
                    if (ocultable)
                      FilledButton(
                        onPressed: () => _accion(context, '/admin/members/reports/${r['id']}/resolve', {'action': 'HIDE'}, 'Contenido ocultado.', recargar),
                        child: const Text('Ocultar'),
                      ),
                    OutlinedButton(
                      onPressed: () => _accion(context, '/admin/members/reports/${r['id']}/resolve', {'action': 'SUSPEND'}, 'Persona suspendida.', recargar),
                      child: Text('Suspender', style: TextStyle(color: GemPalette.danger)),
                    ),
                    TextButton(
                      onPressed: () => _accion(context, '/admin/members/reports/${r['id']}/resolve', {'action': 'DISMISS'}, 'Denuncia descartada.', recargar),
                      child: const Text('Descartar'),
                    ),
                  ]),
                ]),
              ),
            );
          },
        ),
        const _Codigos(),
      ]),
    );
  }

  Future<void> _accion(BuildContext context, String ruta, Map<String, dynamic> cuerpo, String ok, Future<void> Function() recargar) async {
    try {
      await ApiClient.I.postJson<dynamic>(ruta, body: cuerpo);
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok)));
      await recargar();
      await _cargarResumen();
    } catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userMessageFor(e))));
    }
  }
}

class _Lista extends StatefulWidget {
  const _Lista({required this.ruta, required this.vacio, required this.item, required this.alCambiar});
  final String ruta;
  final String vacio;
  final Widget Function(Map<String, dynamic>, Future<void> Function()) item;
  final Future<void> Function() alCambiar;

  @override
  State<_Lista> createState() => _ListaState();
}

class _ListaState extends State<_Lista> {
  List<Map<String, dynamic>>? _l;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final l = await ApiClient.I.getJson<List<dynamic>>(widget.ruta);
      if (mounted) setState(() => _l = l.map((e) => (e as Map).cast<String, dynamic>()).toList());
    } catch (e) {
      if (mounted) setState(() => _error = userMessageFor(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = _l;
    if (l == null) {
      return Center(child: _error != null ? Text(_error!) : const CircularProgressIndicator());
    }
    return RefreshIndicator(
      onRefresh: () async {
        await _cargar();
        await widget.alCambiar();
      },
      child: l.isEmpty
          ? ListView(children: [Padding(padding: const EdgeInsets.all(40), child: Text(widget.vacio, textAlign: TextAlign.center))])
          : ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [for (final x in l) widget.item(x, _cargar)]),
    );
  }
}

class _Codigos extends StatefulWidget {
  const _Codigos();

  @override
  State<_Codigos> createState() => _CodigosState();
}

class _CodigosState extends State<_Codigos> {
  List<Map<String, dynamic>> _iglesias = const [];
  String? _iglesia;
  int _usos = 30;
  int _dias = 14;
  String? _nuevo;
  List<Map<String, dynamic>> _codigos = const [];

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final c = await ApiClient.I.getJson<List<dynamic>>('/admin/members/codes');
      final i = await ApiClient.I.getJson<List<dynamic>>('/admin/churches');
      if (!mounted) return;
      setState(() {
        _codigos = c.map((e) => (e as Map).cast<String, dynamic>()).toList();
        _iglesias = i.map((e) => (e as Map).cast<String, dynamic>()).where((x) => x['isActive'] == true).toList();
        _iglesia ??= _iglesias.isEmpty ? null : _iglesias.first['id'] as String;
      });
    } catch (_) {}
  }

  Future<void> _crear() async {
    if (_iglesia == null) return;
    try {
      final r = await ApiClient.I.postJson<Map<String, dynamic>>('/admin/members/codes', body: {
        'churchId': _iglesia,
        'maxUses': _usos,
        'expiresInDays': _dias,
      });
      setState(() => _nuevo = r['code'] as String);
      await _cargar();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userMessageFor(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(
        'Quien se registra con el código entra de una vez a la iglesia. Entrégalo en persona y no lo publiques.',
        style: TextStyle(color: GemPalette.textMuted),
      ),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        initialValue: _iglesia,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Iglesia'),
        items: [for (final i in _iglesias) DropdownMenuItem(value: i['id'] as String, child: Text(i['name'] as String? ?? ''))],
        onChanged: (v) => setState(() => _iglesia = v),
      ),
      const SizedBox(height: 12),
      Text('Personas: $_usos'),
      Slider(value: _usos.toDouble(), min: 1, max: 200, divisions: 199, label: '$_usos', onChanged: (v) => setState(() => _usos = v.round())),
      Text('Vence en $_dias días'),
      Slider(value: _dias.toDouble(), min: 1, max: 90, divisions: 89, label: '$_dias', onChanged: (v) => setState(() => _dias = v.round())),
      FilledButton.icon(onPressed: _crear, icon: const Icon(Icons.key_rounded), label: const Text('Crear código')),
      if (_nuevo != null)
        Card(
          margin: const EdgeInsets.only(top: 14),
          child: ListTile(
            title: SelectableText(_nuevo!, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: 2)),
            subtitle: const Text('Cópialo ahora: después solo se verán sus últimos caracteres.'),
            trailing: IconButton(
              tooltip: 'Copiar',
              icon: const Icon(Icons.copy_rounded),
              onPressed: () => Clipboard.setData(ClipboardData(text: _nuevo!)),
            ),
          ),
        ),
      const SizedBox(height: 18),
      for (final k in _codigos)
        ListTile(
          title: Text('····-····-·${(k['hint'] as String? ?? '').substring(1)}'),
          subtitle: Text(
            '${k['churchName']} · ${k['uses']} de ${k['maxUses']} · vence ${DateFormat("d MMM", 'es').format(DateTime.parse(k['expiresAt'] as String).toLocal())}'
            '${k['active'] == true ? '' : ' · ya no sirve'}',
          ),
          trailing: k['active'] == true
              ? IconButton(
                  tooltip: 'Anular',
                  icon: Icon(Icons.block_rounded, color: GemPalette.danger),
                  onPressed: () async {
                    await ApiClient.I.deleteVoid('/admin/members/codes/${k['id']}');
                    await _cargar();
                  },
                )
              : null,
        ),
    ]);
  }
}
