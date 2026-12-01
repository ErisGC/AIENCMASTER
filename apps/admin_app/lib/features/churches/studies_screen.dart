import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/models/domain.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';
import '../../core/widgets/gem_widgets.dart';
import '../../core/widgets/theme_toggle.dart';
import 'estudios_almacen.dart';
import 'lista_viva.dart';

const _maxAudioBytes = 25 * 1024 * 1024;

/// Gestión de estudios/mensajes en audio de una iglesia (subir, listar, borrar).
///
/// Subir no deja a nadie esperando: el estudio aparece enseguida como
/// "Subiendo…", el formulario queda libre y la subida sigue aunque se salga
/// de la pantalla. Si el servidor no la acepta, "Revisar" devuelve lo escrito
/// y el audio elegido al formulario.
class StudiesScreen extends StatefulWidget {
  final String churchId;
  final String churchName;

  /// Lo que quedó de una subida que no se aceptó, para revisarlo.
  final BorradorEstudio? borrador;
  const StudiesScreen({
    super.key,
    required this.churchId,
    required this.churchName,
    this.borrador,
  });

  @override
  State<StudiesScreen> createState() => _StudiesScreenState();
}

class _StudiesScreenState extends State<StudiesScreen> {
  final _teacherCtrl = TextEditingController();
  final _topicCtrl = TextEditingController();
  final _outlineCtrl = TextEditingController();

  PlatformFile? _audio;
  String? _error;

  /// Un doble toque en Subir no debe validar el formulario ya vacío.
  final _pausa = PausaTrasEnviar();

  late final ListaViva<ChurchStudy> _lista = Estudios.de(widget.churchId);

  @override
  void initState() {
    super.initState();
    _lista.addListener(_cambio);
    Estudios.registrarFormulario(widget.churchId, _recibirBorrador);
    final b = widget.borrador;
    if (b != null) _ponerBorrador(b);
    _lista.refrescar();
  }

  @override
  void dispose() {
    _lista.removeListener(_cambio);
    Estudios.soltarFormulario(widget.churchId, _recibirBorrador);
    _pausa.soltar();
    _teacherCtrl.dispose();
    _topicCtrl.dispose();
    _outlineCtrl.dispose();
    super.dispose();
  }

  void _cambio() {
    if (mounted) setState(() {});
  }

  void _recibirBorrador(BorradorEstudio b) {
    if (!mounted) return;
    setState(() => _ponerBorrador(b));
  }

  void _ponerBorrador(BorradorEstudio b) {
    _teacherCtrl.text = b.ensenador;
    _topicCtrl.text = b.tema;
    _outlineCtrl.text = b.bosquejo;
    _audio = b.audio;
    _error = null;
  }

  Future<void> _pickAudio() async {
    try {
      final res = await FilePicker.platform.pickFiles(type: FileType.audio);
      final file = res?.files.single;
      if (file == null || !mounted) return;
      if (file.size > _maxAudioBytes) {
        setState(() => _error = 'El audio supera el máximo de 25 MB.');
        return;
      }
      setState(() {
        _audio = file;
        _error = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'No se pudo abrir el selector de audio.');
      }
    }
  }

  void _submit() {
    if (_pausa.activa) return;
    final teacher = _teacherCtrl.text.trim();
    final topic = _topicCtrl.text.trim();
    if (teacher.isEmpty || topic.isEmpty) {
      setState(() => _error = 'El enseñador y el tema son obligatorios.');
      return;
    }
    final audio = _audio;
    if (audio == null || audio.path == null) {
      setState(() => _error = 'Selecciona el archivo de audio.');
      return;
    }
    final b = BorradorEstudio(
      churchId: widget.churchId,
      churchName: widget.churchName,
      ensenador: teacher,
      tema: topic,
      bosquejo: _outlineCtrl.text,
      audio: audio,
    );
    // El formulario queda libre enseguida; la lista ya muestra la subida.
    _pausa.empezar();
    _teacherCtrl.clear();
    _topicCtrl.clear();
    _outlineCtrl.clear();
    setState(() {
      _audio = null;
      _error = null;
    });
    FocusScope.of(context).unfocus();
    subirEstudio(b, nav: Navigator.of(context));
  }

  Future<void> _openAudio(ChurchStudy s) async {
    await launchUrl(Uri.parse(s.audioUrl), mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final df = DateFormat('d MMM yyyy', 'es');
    return Scaffold(
      appBar: GemAppBar(title: const Text('Estudios en audio')),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _lista.refrescar,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  widget.churchName,
                  style: TextStyle(
                    color: GemPalette.textMuted,
                    fontSize: 12.5,
                  ),
                ),
                const SizedBox(height: 12),
                // El formulario no depende de la carga: se puede llenar
                // mientras llega la lista.
                _buildForm(),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  GemErrorBanner(message: _error!),
                ],
                const SizedBox(height: 18),
                ..._buildLista(df),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildLista(DateFormat df) {
    final lista = _lista;
    if (!lista.tieneDatos) {
      final e = lista.error;
      if (e != null && !lista.cargando) {
        return [
          GemErrorBanner(message: Sincronia.motivoDe(e)),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Reintentar'),
              onPressed: lista.refrescar,
            ),
          ),
        ];
      }
      return [
        const SizedBox(
          height: 220,
          child: Esqueleto(filas: 3, conAvatar: false, padding: EdgeInsets.zero),
        ),
      ];
    }
    final items = lista.items;
    return [
      if (lista.sinConexion) ...[
        const AvisoSinConexion(),
        const SizedBox(height: 8),
      ],
      Text('Publicados (${lista.visibles})',
          style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      if (items.isEmpty)
        Padding(
          padding: EdgeInsets.symmetric(vertical: 18),
          child: Text(
            'Aún no hay estudios. Sube el primero arriba.',
            style: TextStyle(color: GemPalette.textMuted),
          ),
        )
      else
        for (final s in items)
          KeyedSubtree(
            key: ValueKey<String>(lista.claveDe(s.id)),
            child: MarcaPendiente(
              pendiente: lista.pendiente(s.id),
              borrando: lista.borrando(s.id),
              child: lista.esNuevo(s.id)
                  ? AparecerSuave(child: _buildItem(s, df))
                  : _buildItem(s, df),
            ),
          ),
    ];
  }

  Widget _buildForm() {
    return GemCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Nuevo estudio',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          TextField(
            controller: _teacherCtrl,
            maxLength: 150,
            decoration: const InputDecoration(
              labelText: 'Enseñador',
              counterText: '',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _topicCtrl,
            maxLength: 200,
            decoration: const InputDecoration(
              labelText: 'Tema',
              counterText: '',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _outlineCtrl,
            maxLength: 8000,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'Bosquejo (opcional)',
              alignLabelWithHint: true,
              counterText: '',
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.audiotrack_outlined, size: 18),
            label: Text(_audio == null ? 'Seleccionar audio' : 'Cambiar audio'),
            onPressed: _pickAudio,
          ),
          if (_audio != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '${_audio!.name}  ·  ${(_audio!.size / (1024 * 1024)).toStringAsFixed(1)} MB',
                style: TextStyle(
                    color: GemPalette.emerald, fontSize: 12),
              ),
            ),
          const SizedBox(height: 14),
          GemPrimaryButton(
            label: 'Subir estudio',
            onPressed: _submit,
          ),
        ],
      ),
    );
  }

  Widget _buildItem(ChurchStudy s, DateFormat df) {
    final pendiente = _lista.pendiente(s.id);
    final subiendo = _lista.esNuevo(s.id);
    final fecha = subiendo
        ? '  ·  Subiendo…'
        : (s.createdAt != null ? '  ·  ${df.format(s.createdAt!)}' : '');
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GemCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(s.topic,
                style: const TextStyle(
                    fontWeight: FontWeight.w700, fontSize: 15)),
            const SizedBox(height: 2),
            Text(
              s.teacherName + fecha,
              style:
                  TextStyle(color: GemPalette.textMuted, fontSize: 12),
            ),
            if (s.outline != null && s.outline!.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                s.outline!,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, height: 1.4),
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                // Mientras sube aún no hay audio que escuchar ni id que
                // borrar en el servidor.
                TextButton.icon(
                  icon: const Icon(Icons.play_circle_outline, size: 18),
                  label: const Text('Escuchar'),
                  onPressed: subiendo || s.audioUrl.isEmpty
                      ? null
                      : () => _openAudio(s),
                ),
                const Spacer(),
                TextButton.icon(
                  icon: Icon(Icons.delete_outline,
                      size: 18, color: pendiente ? null : GemPalette.danger),
                  label: Text('Eliminar',
                      style: TextStyle(
                          color: pendiente ? null : GemPalette.danger)),
                  onPressed: pendiente
                      ? null
                      : () => eliminarEstudio(context, s,
                          churchId: widget.churchId),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
