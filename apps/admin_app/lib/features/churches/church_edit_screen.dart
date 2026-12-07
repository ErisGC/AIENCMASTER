import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/ajustes/ajustes_app.dart';
import '../../core/models/domain.dart';
import '../../core/state/locator.dart';
import '../../core/sync/sincronia.dart';
import '../../core/theme/gem_palette.dart';
import '../../core/widgets/fluidez.dart';
import '../../core/widgets/gem_widgets.dart';
import 'church_announcements_screen.dart';
import 'directors_screen.dart';
import 'iglesias_almacen.dart';
import 'studies_screen.dart';
import '../../core/widgets/theme_toggle.dart';

/// Edición de iglesia. La app cubre ya todo lo que necesita el admin desde
/// el campo:
///   - Datos generales (nombre, ciudad, dirección, asistencia)
///   - Representantes y estudios (pantallas propias)
///   - Activar / desactivar
///   - Imágenes (logo + portada) via image_picker
///   - Ubicación en mapa (tap = poner marker, "Usar mi ubicación", quitar)
///
/// Se pinta al instante con lo que ya se sabe de la iglesia (la lista o la
/// memoria del teléfono) y se pone al día por detrás sin pisar lo que la
/// persona ya cambió. Guardar se cierra enseguida: la tarjeta de la lista
/// muestra lo nuevo mientras se envía (ver `guardarIglesia`).
class ChurchEditScreen extends StatefulWidget {
  final String churchId;
  const ChurchEditScreen({super.key, required this.churchId});

  @override
  State<ChurchEditScreen> createState() => _ChurchEditScreenState();
}

class _ChurchEditScreenState extends State<ChurchEditScreen> {
  Church? _initial;
  final _nameCtrl = TextEditingController();
  final _cityCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _avgAttendanceCtrl = TextEditingController();
  bool _isActive = true;

  // Lo que puede hacer la cuenta en esta iglesia. El nombre y el estado
  // (activa o inactiva) solo los cambian la principal y quien tiene el
  // permiso general de iglesias: la API ignora esos campos para los demás.
  AdminAccount? get _cuenta => Locator.authState.account;
  bool get _gestionaTodas => _cuenta?.gestionaTodasLasIglesias ?? false;
  bool _permiso(ChurchPermission p) =>
      _cuenta?.hasChurchPermission(widget.churchId, p) ?? false;
  bool get _puedeEditar => _permiso(ChurchPermission.EDIT_CHURCH_INFO);
  bool get _puedeDirectivos => _permiso(ChurchPermission.MANAGE_DIRECTORS);
  bool get _puedeContenido =>
      _permiso(ChurchPermission.MANAGE_CHURCH_ANNOUNCEMENTS);

  // Imágenes seleccionadas localmente (pendientes de subir).
  File? _newMainImage;
  File? _newCoverImage;
  String? _newMainImageName;
  String? _newCoverImageName;

  // Ubicación (mapa).
  LatLng? _point;
  bool _locationCleared = false;

  /// Ya hay datos en el formulario (de la lista, del teléfono o del
  /// servidor). Mientras no, se ve la silueta.
  bool _cargado = false;

  /// La primera carga falló y no había nada que mostrar.
  Object? _errorCarga;

  /// El último refresco no tuvo red: se ve lo que ya se sabía.
  bool _sinConexion = false;

  /// El cambio de estado se está guardando: el servidor solo sabe invertirlo,
  /// así que no se ofrece otro hasta que responda.
  bool _cambiandoEstado = false;

  /// Ya se tocó Guardar (un segundo toque no debe cerrar otra pantalla).
  bool _cerrando = false;

  bool _locating = false;
  String? _error;

  /// Campos que la persona ya cambió: un refresco que llegue después no los
  /// pisa. [_rellenando] distingue lo que escribe la app de lo que escribe
  /// la persona.
  final Set<TextEditingController> _tocados = {};
  final Map<TextEditingController, String> _puesto = {};
  bool _rellenando = false;
  bool _puntoTocado = false;

  final MapController _mapController = MapController();
  final ImagePicker _picker = ImagePicker();

  String get _id => widget.churchId;

  bool get _hayCambios =>
      _tocados.isNotEmpty ||
      _puntoTocado ||
      _newMainImage != null ||
      _newCoverImage != null;

  @override
  void initState() {
    super.initState();
    for (final c in [_nameCtrl, _cityCtrl, _addressCtrl, _avgAttendanceCtrl]) {
      c.addListener(() {
        if (_rellenando || _tocados.contains(c)) return;
        // Tocar el campo sin escribir (mover el cursor) no cuenta.
        if (c.text == (_puesto[c] ?? '')) return;
        if (mounted) setState(() => _tocados.add(c));
      });
    }
    final conocida = Iglesias.conocida(_id);
    if (conocida != null) _rellenar(conocida);
    final borrador = Iglesias.tomarBorrador(_id);
    if (borrador != null) _aplicarBorrador(borrador);
    _cargar();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _cityCtrl.dispose();
    _addressCtrl.dispose();
    _avgAttendanceCtrl.dispose();
    _mapController.dispose();
    super.dispose();
  }

  /// Pone los datos de [c] en el formulario, salvo lo que la persona ya
  /// cambió.
  void _rellenar(Church c) {
    _initial = c;
    _rellenando = true;
    void poner(TextEditingController ctrl, String v) {
      if (_tocados.contains(ctrl)) return;
      _puesto[ctrl] = v;
      if (ctrl.text != v) ctrl.text = v;
    }

    poner(_nameCtrl, c.name);
    poner(_cityCtrl, c.city);
    poner(_addressCtrl, c.address ?? '');
    poner(
      _avgAttendanceCtrl,
      c.avgAttendance != null ? c.avgAttendance.toString() : '',
    );
    _rellenando = false;
    if (!_cambiandoEstado) _isActive = c.isActive;
    if (!_puntoTocado) {
      _point = c.mapsLat != null && c.mapsLng != null
          ? LatLng(c.mapsLat!, c.mapsLng!)
          : null;
    }
    _cargado = true;
  }

  /// Lo que quedó de un guardado que el servidor no aceptó ("Revisar").
  void _aplicarBorrador(BorradorIglesia b) {
    _rellenando = true;
    _nameCtrl.text = b.nombre;
    _cityCtrl.text = b.ciudad;
    _addressCtrl.text = b.direccion;
    _avgAttendanceCtrl.text = b.asistenciaTexto;
    _rellenando = false;
    _tocados.addAll([_nameCtrl, _cityCtrl, _addressCtrl, _avgAttendanceCtrl]);
    if (b.quitarUbicacion) {
      _point = null;
      _locationCleared = true;
      _puntoTocado = true;
    } else if (b.lat != null && b.lng != null) {
      _point = LatLng(b.lat!, b.lng!);
      _puntoTocado = true;
    }
    _newMainImage = b.principal;
    _newMainImageName = b.nombrePrincipal;
    _newCoverImage = b.portada;
    _newCoverImageName = b.nombrePortada;
  }

  Future<void> _cargar() async {
    final lista = Iglesias.lista;
    final desde = lista.marca();
    try {
      final c = await Locator.churches.get(
        _id,
        enCache: (g) {
          if (!mounted || _cargado) return;
          setState(() => _rellenar(g));
        },
      );
      if (!mounted) return;
      Iglesias.recordarFicha(c);
      lista.refrescarUno(c, desde: desde);
      // Con un guardado en curso, lo del servidor todavía es lo viejo.
      final vista = lista.pendiente(_id) ? (Iglesias.conocida(_id) ?? c) : c;
      setState(() {
        _rellenar(vista);
        _errorCarga = null;
        _sinConexion = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (_cargado) {
          _sinConexion = Sincronia.esDeRed(e);
        } else {
          _errorCarga = e;
        }
      });
      if (_cargado && !Sincronia.esDeRed(e)) {
        Sincronia.I.avisarFallo('No se pudo actualizar la iglesia', e);
      }
    }
  }

  Future<void> _reintentar() async {
    setState(() => _errorCarga = null);
    await _cargar();
  }

  Future<void> _pickImage(bool isCover) async {
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 2400,
        imageQuality: 88,
      );
      if (picked == null || !mounted) return;
      setState(() {
        if (isCover) {
          _newCoverImage = File(picked.path);
          _newCoverImageName = picked.name;
        } else {
          _newMainImage = File(picked.path);
          _newMainImageName = picked.name;
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'No se pudo abrir el selector de imágenes.');
      }
    }
  }

  Future<void> _useMyLocation() async {
    if (_locating) return;
    setState(() {
      _locating = true;
      _error = null;
    });
    try {
      // Pedimos permiso si todavía no se ha concedido.
      LocationPermission perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (!mounted) return;
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        setState(
          () => _error =
              'Sin permiso de ubicación. Concédelo desde los ajustes de la app.',
        );
        return;
      }
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!mounted) return;
      if (!enabled) {
        setState(
          () => _error =
              'El GPS está apagado. Actívalo desde los ajustes del sistema.',
        );
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      if (!mounted) return;
      _setPoint(LatLng(pos.latitude, pos.longitude), recenter: true);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'No se pudo obtener la ubicación actual.');
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  void _setPoint(LatLng p, {bool recenter = false}) {
    setState(() {
      _point = LatLng(
        double.parse(p.latitude.toStringAsFixed(7)),
        double.parse(p.longitude.toStringAsFixed(7)),
      );
      _locationCleared = false;
      _puntoTocado = true;
    });
    if (recenter) _mapController.move(_point!, 15);
  }

  void _clearLocation() {
    setState(() {
      _point = null;
      _locationCleared = true;
      _puntoTocado = true;
    });
  }

  Future<void> _openInMaps() async {
    final p = _point;
    if (p == null) return;
    final url = Uri.parse(
      'https://www.google.com/maps?q=${p.latitude},${p.longitude}',
    );
    await launchUrl(url, mode: LaunchMode.externalApplication);
  }

  void _save() {
    if (_cerrando) return;
    final name = _nameCtrl.text.trim();
    final city = _cityCtrl.text.trim();
    if (name.isEmpty || city.isEmpty) {
      setState(() => _error = 'Nombre y ciudad son obligatorios.');
      return;
    }
    final avgTexto = _avgAttendanceCtrl.text.trim();
    if (avgTexto.isNotEmpty) {
      final avg = int.tryParse(avgTexto);
      if (avg == null || avg < 0) {
        setState(() => _error = 'Asistencia promedio inválida.');
        return;
      }
    }
    _cerrando = true;
    final nav = Navigator.of(context);
    // El estado activa/inactiva no viaja aquí: se guarda aparte en cuanto
    // se cambia, y así Guardar no puede deshacerlo con un valor viejo. El
    // nombre solo se envía si la cuenta gestiona todas las iglesias (ver
    // `guardarIglesia`).
    guardarIglesia(
      BorradorIglesia(
        id: _id,
        nombre: name,
        ciudad: city,
        direccion: _addressCtrl.text.trim(),
        asistenciaTexto: avgTexto,
        lat: _point?.latitude,
        lng: _point?.longitude,
        quitarUbicacion: _locationCleared && _point == null,
        principal: _newMainImage,
        nombrePrincipal: _newMainImageName,
        portada: _newCoverImage,
        nombrePortada: _newCoverImageName,
      ),
      nav: nav,
    );
    // Se cierra ya: la lista muestra lo nuevo y lo envía por detrás.
    nav.pop();
  }

  Future<void> _toggle() async {
    if (_cambiandoEstado) return;
    final activa = _isActive;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(activa ? 'Marcar como inactiva' : 'Reactivar iglesia'),
        content: Text(
          activa
              ? '¿Confirmas que esta iglesia ya no está activa? Dejará de aparecer en el listado público.'
              : '¿Reactivar esta iglesia para que vuelva a aparecer en el listado público?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirmar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted || _cambiandoEstado) return;
    final objetivo = !activa;
    final lista = Iglesias.lista;
    int? op;
    await optimista<Church>(
      aplicar: () {
        if (mounted) {
          setState(() {
            _isActive = objetivo;
            _cambiandoEstado = true;
          });
        }
        op = lista.cambiar(_id, (c) => c.conEstado(objetivo));
      },
      tarea: () => lista.enFila(_id, () => ponerEstadoIglesia(_id, objetivo)),
      confirmar: (c) {
        Iglesias.fichaConfirmada(c);
        lista.confirmarCambio(op!, _id, c);
        if (mounted) {
          setState(() {
            _isActive = c.isActive;
            _cambiandoEstado = false;
          });
        }
      },
      revertir: (_) {
        lista.revertirCambio(op!, _id);
        if (mounted) {
          setState(() {
            _isActive = activa;
            _cambiandoEstado = false;
          });
        }
      },
      queFallo: objetivo
          ? 'No se pudo reactivar la iglesia'
          : 'No se pudo marcar la iglesia como inactiva',
    );
  }

  @override
  Widget build(BuildContext context) {
    final Widget cuerpo;
    if (!_cargado) {
      final e = _errorCarga;
      cuerpo = e != null
          ? GemListMessage(
              message: Sincronia.motivoDe(e),
              isError: true,
              onRetry: _reintentar,
            )
          : const Esqueleto(conAvatar: false, filas: 5, alto: 64);
    } else {
      cuerpo = SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_sinConexion) ...[
                const AvisoSinConexion(),
                const SizedBox(height: 6),
              ],
              _buildDataCard(),
              const SizedBox(height: 14),
              _buildManageCard(),
              // Imágenes y ubicación solo con permiso de editar la ficha; sin
              // él, la pantalla es de consulta.
              if (_puedeEditar) ...[
                const SizedBox(height: 14),
                _buildImagesCard(),
                const SizedBox(height: 14),
                _buildMapCard(),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                GemErrorBanner(message: _error!),
              ],
              if (_puedeEditar) ...[
                const SizedBox(height: 16),
                GemPrimaryButton(label: 'Guardar cambios', onPressed: _save),
              ],
              if (_gestionaTodas) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  icon: Icon(
                    _isActive
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                  label: Text(
                    _isActive ? 'Marcar como inactiva' : 'Reactivar iglesia',
                  ),
                  onPressed: _cambiandoEstado ? null : _toggle,
                ),
              ],
            ],
          ),
        ),
      );
    }
    return DiscardGuard(
      dirty: _hayCambios,
      child: Scaffold(
        appBar: GemAppBar(
          title: Text(
            _initial?.name ?? (_puedeEditar ? 'Editar iglesia' : 'Iglesia'),
          ),
        ),
        body: cuerpo,
      ),
    );
  }

  Widget _buildManageCard() {
    final name = _initial?.name ?? _nameCtrl.text.trim();
    return GemCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Contenido de la iglesia',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            'Gestiona los representantes y los estudios en audio que aparecen '
            'en la página pública de esta iglesia.',
            style: TextStyle(
              color: GemPalette.textMuted,
              fontSize: 12,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 6),
          if (!_puedeDirectivos && !_puedeContenido)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: _nota(
                'No tienes permisos para los representantes, los anuncios ni '
                'los estudios de esta iglesia. Si los necesitas, pídeselos a '
                'la cuenta principal.',
              ),
            ),
          if (_puedeDirectivos)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.groups_outlined, color: GemPalette.sapphire),
              title: const Text('Representantes'),
              subtitle: const Text('Nombre, cargo, celular, correo y foto'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => DirectorsScreen(
                    churchId: widget.churchId,
                    churchName: name,
                  ),
                ),
              ),
            ),
          if (_puedeDirectivos && _puedeContenido) const Divider(height: 8),
          if (_puedeContenido) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.campaign_outlined, color: GemPalette.emerald),
              title: const Text('Anuncios de la iglesia'),
              subtitle: const Text('Publica y edita los anuncios locales'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ChurchAnnouncementsScreen(
                    churchId: widget.churchId,
                    churchName: name,
                  ),
                ),
              ),
            ),
            const Divider(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.audiotrack_outlined,
                color: GemPalette.amethyst,
              ),
              title: const Text('Estudios en audio'),
              subtitle: const Text('Sube mensajes con enseñador y tema'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => StudiesScreen(
                    churchId: widget.churchId,
                    churchName: name,
                  ),
                ),
              ),
            ),
          ],
          if (_puedeDirectivos != _puedeContenido)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: _nota(
                _puedeDirectivos
                    ? 'Los anuncios y los estudios de esta iglesia necesitan '
                          'otro permiso que no tienes.'
                    : 'Los representantes de esta iglesia necesitan otro '
                          'permiso que no tienes.',
              ),
            ),
        ],
      ),
    );
  }

  Widget _nota(String texto) => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: GemPalette.chip,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.info_outline, size: 17, color: GemPalette.textMuted),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            texto,
            style: TextStyle(
              color: GemPalette.textMuted,
              fontSize: 12.5,
              height: 1.4,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _buildDataCard() {
    return GemCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Datos generales',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (!_puedeEditar) ...[
            const SizedBox(height: 6),
            _nota(
              'Puedes consultar estos datos, pero cambiarlos requiere el '
              'permiso de editar la información de la iglesia.',
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _nameCtrl,
            enabled: _puedeEditar && _gestionaTodas,
            decoration: InputDecoration(
              labelText: 'Nombre',
              helperText: _puedeEditar && !_gestionaTodas
                  ? 'El nombre lo cambia la cuenta principal.'
                  : null,
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _cityCtrl,
            enabled: _puedeEditar,
            decoration: const InputDecoration(labelText: 'Ciudad'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _addressCtrl,
            enabled: _puedeEditar,
            decoration: const InputDecoration(
              labelText: 'Dirección (opcional)',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _avgAttendanceCtrl,
            enabled: _puedeEditar,
            decoration: const InputDecoration(
              labelText: 'Asistencia promedio (opcional)',
              hintText: 'Ej: 120',
            ),
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          ),
          // El estado solo lo cambian la principal y quien tiene el permiso
          // general de iglesias; los demás lo ven sin poder tocarlo.
          if (_gestionaTodas) ...[
            const SizedBox(height: 16),
            // Antes este interruptor solo cambiaba el formulario y el botón
            // de abajo invertía el estado en el servidor: juntos podían
            // dejarla al revés de lo anunciado. Ahora los dos hacen lo mismo,
            // al instante.
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: _isActive,
              onChanged: _cambiandoEstado ? null : (_) => _toggle(),
              title: const Text('Iglesia activa'),
              subtitle: Text(
                'Si está inactiva no aparece en el listado público. '
                'El cambio se aplica enseguida, sin tocar Guardar.',
                style: TextStyle(color: GemPalette.textMuted, fontSize: 12),
              ),
            ),
          ] else ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(
                  _isActive ? Icons.check_circle_outline : Icons.block,
                  size: 18,
                  color: _isActive ? GemPalette.emerald : GemPalette.danger,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _isActive
                        ? 'Iglesia activa. Su estado lo cambia la cuenta principal.'
                        : 'Iglesia inactiva. Su estado lo cambia la cuenta principal.',
                    style: TextStyle(
                      color: GemPalette.textMuted,
                      fontSize: 12.5,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildImagesCard() {
    return GemCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Imágenes', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            'Se suben a Cloudinary al guardar los cambios. Toca el botón '
            'para reemplazar la imagen actual.',
            style: TextStyle(
              color: GemPalette.textMuted,
              fontSize: 12,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 14),
          _ImageSlot(
            label: 'Principal (tarjeta)',
            currentUrl: _initial?.mainImageUrl,
            uploading: Iglesias.imagenLocal(_id),
            newFile: _newMainImage,
            onPick: () => _pickImage(false),
            onClear: _newMainImage != null
                ? () => setState(() => _newMainImage = null)
                : null,
          ),
          const SizedBox(height: 12),
          _ImageSlot(
            label: 'Portada (detalle)',
            currentUrl: _initial?.coverImageUrl,
            uploading: Iglesias.portadaLocal(_id),
            newFile: _newCoverImage,
            onPick: () => _pickImage(true),
            onClear: _newCoverImage != null
                ? () => setState(() => _newCoverImage = null)
                : null,
          ),
        ],
      ),
    );
  }

  Widget _buildMapCard() {
    return GemCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Ubicación',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (_point != null)
                TextButton.icon(
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const Text('Ver en Maps'),
                  onPressed: _openInMaps,
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Toca el mapa para fijar la ubicación de la iglesia, o usa '
            'el botón de tu ubicación actual.',
            style: TextStyle(
              color: GemPalette.textMuted,
              fontSize: 12,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(
              height: 260,
              child: FlutterMap(
                mapController: _mapController,
                options: MapOptions(
                  initialCenter:
                      _point ??
                      const LatLng(10.9685, -74.7813), // Barranquilla, default
                  initialZoom: _point != null ? 15 : 6,
                  onTap: (tapPos, point) => _setPoint(point),
                ),
                children: [
                  TileLayer(
                    urlTemplate:
                        'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'co.aienc.admin',
                    maxZoom: 19,
                  ),
                  if (_point != null)
                    MarkerLayer(
                      markers: [
                        Marker(
                          point: _point!,
                          width: 44,
                          height: 44,
                          child: Icon(
                            Icons.location_on,
                            color: GemPalette.emerald,
                            size: 44,
                            shadows: [
                              Shadow(blurRadius: 6, color: Colors.black54),
                            ],
                          ),
                        ),
                      ],
                    ),
                  // La licencia de OpenStreetMap (ODbL) exige mostrar la
                  // atribución sobre el mapa.
                  RichAttributionWidget(
                    attributions: [
                      TextSourceAttribution(
                        'OpenStreetMap contributors',
                        onTap: () => launchUrl(
                          Uri.parse('https://www.openstreetmap.org/copyright'),
                          mode: LaunchMode.externalApplication,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: _locating
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.my_location, size: 18),
                  label: const Text('Usar mi ubicación'),
                  onPressed: _locating ? null : _useMyLocation,
                ),
              ),
              const SizedBox(width: 10),
              if (_point != null)
                OutlinedButton.icon(
                  icon: Icon(Icons.close, size: 18, color: GemPalette.danger),
                  label: Text(
                    'Quitar',
                    style: TextStyle(color: GemPalette.danger),
                  ),
                  onPressed: _clearLocation,
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: GemPalette.danger),
                  ),
                ),
            ],
          ),
          if (_point != null) ...[
            const SizedBox(height: 8),
            Text(
              'Lat ${_point!.latitude}  ·  Lng ${_point!.longitude}',
              style: TextStyle(
                color: GemPalette.textMuted,
                fontSize: 12,
                fontFamily: 'monospace',
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ImageSlot extends StatelessWidget {
  final String label;
  final String? currentUrl;

  /// Imagen de un guardado anterior que todavía se está subiendo.
  final File? uploading;
  final File? newFile;
  final VoidCallback onPick;
  final VoidCallback? onClear;

  const _ImageSlot({
    required this.label,
    required this.currentUrl,
    this.uploading,
    required this.newFile,
    required this.onPick,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: GemPalette.textMuted,
          ),
        ),
        const SizedBox(height: 6),
        Container(
          height: 140,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            color: GemPalette.surface,
            border: Border.all(color: GemPalette.borderSoft),
            image: _imageProvider() != null
                ? DecorationImage(image: _imageProvider()!, fit: BoxFit.cover)
                : null,
          ),
          alignment: Alignment.center,
          child: _imageProvider() == null
              ? Icon(
                  Icons.image_outlined,
                  color: GemPalette.textMuted,
                  size: 32,
                )
              : null,
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                newFile != null
                    ? 'Nueva imagen seleccionada. Se sube al guardar.'
                    : uploading != null
                        ? 'Subiendo la imagen nueva…'
                        : (currentUrl != null ? 'Imagen actual' : 'Sin imagen'),
                style: TextStyle(
                  color: newFile != null
                      ? GemPalette.emerald
                      : GemPalette.textMuted,
                  fontSize: 11.5,
                ),
              ),
            ),
            if (newFile != null && onClear != null)
              TextButton(onPressed: onClear, child: const Text('Quitar')),
            TextButton.icon(
              icon: Icon(
                newFile != null ? Icons.refresh : Icons.upload_outlined,
                size: 16,
              ),
              label: Text(
                newFile != null
                    ? 'Otra'
                    : (currentUrl != null || uploading != null
                        ? 'Cambiar'
                        : 'Subir'),
              ),
              onPressed: onPick,
            ),
          ],
        ),
      ],
    );
  }

  ImageProvider? _imageProvider() {
    if (newFile != null) return FileImage(newFile!);
    if (uploading != null) return FileImage(uploading!);
    if (currentUrl != null && currentUrl!.isNotEmpty) {
      // Con el ahorro de datos, la versión liviana de Cloudinary.
      return NetworkImage(Ajustes.I.foto(currentUrl!, ancho: 1200));
    }
    return null;
  }
}
