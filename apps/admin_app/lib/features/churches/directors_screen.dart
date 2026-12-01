import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/ajustes/ajustes_app.dart';
import '../../core/models/domain.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';
import '../../core/widgets/gem_widgets.dart';
import '../../core/widgets/theme_toggle.dart';
import 'lista_viva.dart';
import 'representantes_almacen.dart';

/// Gestión de representantes/directores de una iglesia: crear, editar
/// (nombre, cargo, celular, correo, foto) y eliminar.
///
/// Cada cambio se ve en la lista al instante (con la foto elegida en el
/// teléfono mientras se sube) y el formulario queda libre para el siguiente.
/// Si el servidor no acepta, el aviso ofrece "Revisar", que devuelve lo
/// escrito al formulario.
class DirectorsScreen extends StatefulWidget {
  final String churchId;
  final String churchName;

  /// Lo que quedó de un guardado que no se aceptó, para revisarlo.
  final BorradorRepresentante? borrador;
  const DirectorsScreen({
    super.key,
    required this.churchId,
    required this.churchName,
    this.borrador,
  });

  @override
  State<DirectorsScreen> createState() => _DirectorsScreenState();
}

class _DirectorsScreenState extends State<DirectorsScreen> {
  final _nameCtrl = TextEditingController();
  final _roleCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();

  final _picker = ImagePicker();
  File? _newPhoto;
  String? _currentPhotoUrl;

  String? _editingId; // null = modo crear
  String? _error;

  /// Un doble toque en Agregar no debe validar el formulario ya vacío.
  final _pausa = PausaTrasEnviar();

  late final ListaViva<ChurchDirector> _lista =
      Representantes.de(widget.churchId);

  @override
  void initState() {
    super.initState();
    _lista.addListener(_cambio);
    Representantes.registrarFormulario(widget.churchId, _recibirBorrador);
    final b = widget.borrador;
    if (b != null) _ponerBorrador(b);
    _lista.refrescar();
  }

  @override
  void dispose() {
    _lista.removeListener(_cambio);
    Representantes.soltarFormulario(widget.churchId, _recibirBorrador);
    _pausa.soltar();
    _nameCtrl.dispose();
    _roleCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    super.dispose();
  }

  void _cambio() {
    if (mounted) setState(() {});
  }

  /// "Revisar" desde el aviso: lo escrito vuelve al formulario.
  void _recibirBorrador(BorradorRepresentante b) {
    if (!mounted) return;
    setState(() => _ponerBorrador(b));
  }

  void _ponerBorrador(BorradorRepresentante b) {
    _editingId = b.editandoId;
    _nameCtrl.text = b.nombre;
    _roleCtrl.text = b.cargo;
    _phoneCtrl.text = b.celular;
    _emailCtrl.text = b.correo;
    _newPhoto = b.foto;
    _currentPhotoUrl = b.fotoActual;
    _error = null;
  }

  void _resetForm() {
    _editingId = null;
    _nameCtrl.clear();
    _roleCtrl.clear();
    _phoneCtrl.clear();
    _emailCtrl.clear();
    _newPhoto = null;
    _currentPhotoUrl = null;
  }

  void _startEdit(ChurchDirector d) {
    setState(() {
      _editingId = d.id;
      _nameCtrl.text = d.displayName;
      _roleCtrl.text = d.role;
      _phoneCtrl.text = d.phone ?? '';
      _emailCtrl.text = d.email ?? '';
      _newPhoto = null;
      _currentPhotoUrl = d.photoUrl;
      _error = null;
    });
  }

  Future<void> _pickPhoto() async {
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1200,
        imageQuality: 85,
      );
      if (picked == null || !mounted) return;
      setState(() => _newPhoto = File(picked.path));
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'No se pudo abrir el selector de imágenes.');
      }
    }
  }

  void _submit() {
    if (_pausa.activa) return;
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'El nombre es obligatorio.');
      return;
    }
    final editando = _editingId;
    // Si mientras tanto alguien lo borró (o se está borrando), no hay qué
    // editar.
    if (editando != null && _lista.pendiente(editando)) {
      setState(() => _error = 'Espera a que termine el cambio anterior.');
      return;
    }
    final b = BorradorRepresentante(
      churchId: widget.churchId,
      churchName: widget.churchName,
      editandoId: editando,
      nombre: name,
      cargo: _roleCtrl.text,
      celular: _phoneCtrl.text,
      correo: _emailCtrl.text,
      foto: _newPhoto,
      fotoActual: _currentPhotoUrl,
    );
    // El formulario queda libre enseguida; la lista ya muestra el cambio.
    _pausa.empezar();
    setState(() {
      _resetForm();
      _error = null;
    });
    FocusScope.of(context).unfocus();
    guardarRepresentante(b, nav: Navigator.of(context));
  }

  void _delete(ChurchDirector d) {
    eliminarRepresentante(
      context,
      d,
      churchId: widget.churchId,
      alAceptar: () {
        if (mounted && _editingId == d.id) setState(_resetForm);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: GemAppBar(title: const Text('Representantes')),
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
                      color: GemPalette.textMuted, fontSize: 12.5),
                ),
                const SizedBox(height: 12),
                // El formulario no depende de la carga: se puede escribir
                // mientras llega la lista.
                _buildForm(),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  GemErrorBanner(message: _error!),
                ],
                const SizedBox(height: 18),
                ..._buildLista(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildLista() {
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
          height: 200,
          child: Esqueleto(filas: 3, padding: EdgeInsets.zero),
        ),
      ];
    }
    final items = lista.items;
    return [
      if (lista.sinConexion) ...[
        const AvisoSinConexion(),
        const SizedBox(height: 8),
      ],
      Text('Representantes (${lista.visibles})',
          style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      if (items.isEmpty)
        Padding(
          padding: EdgeInsets.symmetric(vertical: 18),
          child: Text(
            'Aún no hay representantes. Agrega el primero arriba.',
            style: TextStyle(color: GemPalette.textMuted),
          ),
        )
      else
        for (final d in items)
          KeyedSubtree(
            key: ValueKey<String>(lista.claveDe(d.id)),
            child: MarcaPendiente(
              pendiente: lista.pendiente(d.id),
              borrando: lista.borrando(d.id),
              child: lista.esNuevo(d.id)
                  ? AparecerSuave(child: _buildItem(d))
                  : _buildItem(d),
            ),
          ),
    ];
  }

  Widget _buildForm() {
    final editing = _editingId != null;
    return GemCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(editing ? 'Editar representante' : 'Nuevo representante',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          Row(
            children: [
              _AvatarPreview(file: _newPhoto, url: _currentPhotoUrl),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.photo_camera_outlined, size: 18),
                  label: Text(_newPhoto != null || _currentPhotoUrl != null
                      ? 'Cambiar foto'
                      : 'Subir foto (opcional)'),
                  onPressed: _pickPhoto,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _nameCtrl,
            maxLength: 150,
            decoration: const InputDecoration(
                labelText: 'Nombre', counterText: ''),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _roleCtrl,
            maxLength: 120,
            decoration: const InputDecoration(
                labelText: 'Cargo (opcional)', counterText: ''),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _phoneCtrl,
            maxLength: 40,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(
                labelText: 'Celular (opcional)', counterText: ''),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _emailCtrl,
            maxLength: 150,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
                labelText: 'Correo (opcional)', counterText: ''),
          ),
          const SizedBox(height: 14),
          GemPrimaryButton(
            label: editing ? 'Guardar cambios' : 'Agregar representante',
            onPressed: _submit,
          ),
          if (editing)
            TextButton(
              onPressed: () => setState(_resetForm),
              child: const Text('Cancelar edición'),
            ),
        ],
      ),
    );
  }

  Widget _buildItem(ChurchDirector d) {
    final contact =
        [d.phone, d.email].whereType<String>().where((e) => e.isNotEmpty);
    final pendiente = _lista.pendiente(d.id);
    final nuevo = _lista.esNuevo(d.id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GemCard(
        child: Row(
          children: [
            _AvatarPreview(
              file: Representantes.fotoLocal(widget.churchId, d.id),
              url: d.photoUrl,
              initial: d.displayName,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(d.displayName,
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 14.5)),
                  if (d.role.isNotEmpty)
                    Text(d.role,
                        style: TextStyle(
                            color: GemPalette.sapphire, fontSize: 12)),
                  if (contact.isNotEmpty)
                    Text(contact.join('  ·  '),
                        style: TextStyle(
                            color: GemPalette.textMuted, fontSize: 12)),
                  if (nuevo)
                    Text('Guardando…',
                        style: TextStyle(
                            color: GemPalette.textMuted,
                            fontSize: 11.5,
                            fontStyle: FontStyle.italic)),
                ],
              ),
            ),
            // Mientras se guarda no se ofrece otro cambio sobre la misma
            // persona (y una nueva aún no tiene id en el servidor).
            IconButton(
              icon: const Icon(Icons.edit_outlined, size: 20),
              onPressed: pendiente ? null : () => _startEdit(d),
              tooltip: 'Editar',
            ),
            IconButton(
              icon: Icon(Icons.delete_outline,
                  size: 20, color: pendiente ? null : GemPalette.danger),
              onPressed: pendiente ? null : () => _delete(d),
              tooltip: 'Eliminar',
            ),
          ],
        ),
      ),
    );
  }
}

class _AvatarPreview extends StatelessWidget {
  final File? file;
  final String? url;
  final String? initial;
  const _AvatarPreview({this.file, this.url, this.initial});

  @override
  Widget build(BuildContext context) {
    ImageProvider? img;
    if (file != null) {
      img = FileImage(file!);
    } else if (url != null && url!.isNotEmpty) {
      // Con el ahorro de datos, la versión liviana de Cloudinary.
      img = NetworkImage(Ajustes.I.foto(url!, ancho: 160));
    }
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: GemPalette.surface,
        border: Border.all(color: GemPalette.borderSoft),
        image: img != null
            ? DecorationImage(image: img, fit: BoxFit.cover)
            : null,
      ),
      alignment: Alignment.center,
      child: img == null
          ? Text(
              (initial != null && initial!.isNotEmpty)
                  ? initial!.characters.first.toUpperCase()
                  : '?',
              style: TextStyle(
                  fontWeight: FontWeight.w800, color: GemPalette.textMuted),
            )
          : null,
    );
  }
}
