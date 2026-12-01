// Lógica de la lista compartida que usan anuncios, iglesias, representantes
// y estudios: lo pendiente encima de lo último que se supo, y refrescos que
// llegan tarde sin deshacer lo ya confirmado.
import 'dart:async';

import 'package:admin_app/features/churches/lista_viva.dart';
import 'package:flutter_test/flutter_test.dart';

class _Cosa {
  const _Cosa(this.id, this.nombre);
  final String id;
  final String nombre;
  @override
  String toString() => '$id:$nombre';
}

/// Servidor de mentira para la lista: cada pedido espera a que la prueba lo
/// complete, para poder cruzar respuestas a propósito.
class _Pedidos {
  final List<Completer<List<_Cosa>>> pendientes = [];
  List<_Cosa>? guardado;

  Future<List<_Cosa>> traer(void Function(List<_Cosa>) enCache) {
    final g = guardado;
    if (g != null) enCache(g);
    final c = Completer<List<_Cosa>>();
    pendientes.add(c);
    return c.future;
  }
}

List<String> _ids(ListaViva<_Cosa> l) => [for (final x in l.items) x.nombre];

void main() {
  late _Pedidos srv;
  late ListaViva<_Cosa> lista;

  setUp(() {
    srv = _Pedidos();
    lista = ListaViva<_Cosa>(idDe: (c) => c.id, traer: srv.traer);
  });

  Future<void> responder(int i, List<_Cosa> l) async {
    srv.pendientes[i].complete(l);
    await pumpEventQueue();
  }

  test('lo guardado en el teléfono se ve antes que lo del servidor', () async {
    srv.guardado = const [_Cosa('a', 'viejo')];
    final f = lista.cargar();
    await pumpEventQueue();
    expect(_ids(lista), ['viejo']);
    expect(lista.cargando, isTrue);
    await responder(0, const [_Cosa('a', 'nuevo')]);
    await f;
    expect(_ids(lista), ['nuevo']);
    expect(lista.error, isNull);
  });

  test('un refresco con error conserva lo que se veía', () async {
    final f = lista.cargar();
    await pumpEventQueue();
    await responder(0, const [_Cosa('a', 'uno')]);
    await f;
    final g = lista.cargar();
    await pumpEventQueue();
    srv.pendientes[1].completeError(StateError('caído'));
    await g;
    expect(_ids(lista), ['uno']);
    expect(lista.error, isA<StateError>());
  });

  test('editar y revertir deja el elemento exactamente igual y en su lugar', () async {
    final f = lista.cargar();
    await pumpEventQueue();
    await responder(0, const [_Cosa('a', 'A'), _Cosa('b', 'B'), _Cosa('c', 'C')]);
    await f;
    final op = lista.cambiar('b', (x) => _Cosa(x.id, 'B2'));
    expect(_ids(lista), ['A', 'B2', 'C']);
    expect(lista.pendiente('b'), isTrue);
    lista.revertirCambio(op, 'b');
    expect(_ids(lista), ['A', 'B', 'C']);
    expect(lista.pendiente('b'), isFalse);

    lista.borrar('b');
    expect(lista.borrando('b'), isTrue);
    expect(lista.visibles, 2);
    lista.revertirBorrado('b');
    expect(_ids(lista), ['A', 'B', 'C']);
  });

  test('dos cambios a la vez: confirmar uno no borra el otro', () async {
    final f = lista.cargar();
    await pumpEventQueue();
    await responder(0, const [_Cosa('a', 'A')]);
    await f;
    final op1 = lista.cambiar('a', (x) => _Cosa(x.id, '${x.nombre}+1'));
    final op2 = lista.cambiar('a', (x) => _Cosa(x.id, '${x.nombre}+2'));
    expect(_ids(lista), ['A+1+2']);
    lista.confirmarCambio(op1, 'a', const _Cosa('a', 'A+1'));
    expect(_ids(lista), ['A+1+2'], reason: 'el segundo sigue pendiente encima');
    lista.revertirCambio(op2, 'a');
    expect(_ids(lista), ['A+1']);
  });

  test('un refresco pedido antes no borra lo recién creado ni revive lo borrado', () async {
    final f = lista.cargar();
    await pumpEventQueue();
    await responder(0, const [_Cosa('a', 'A'), _Cosa('b', 'B')]);
    await f;

    // Sale un refresco; mientras tanto se crea uno y se borra otro.
    final g = lista.cargar();
    await pumpEventQueue();
    lista.agregar(const _Cosa('local-x', 'X'));
    expect(_ids(lista), ['X', 'A', 'B']);
    lista.confirmarNuevo('local-x', const _Cosa('x', 'X'));
    lista.borrar('b');
    lista.confirmarBorrado('b');
    expect(_ids(lista), ['X', 'A']);
    expect(lista.claveDe('x'), 'local-x', reason: 'la tarjeta conserva su clave');

    // La respuesta vieja llega después: no sabe de X y todavía tiene a B.
    await responder(1, const [_Cosa('a', 'A'), _Cosa('b', 'B')]);
    await g;
    expect(_ids(lista), ['X', 'A']);

    // Un refresco pedido después sí manda: si el servidor ya no lo tiene, se va.
    final h = lista.cargar();
    await pumpEventQueue();
    await responder(2, const [_Cosa('a', 'A')]);
    await h;
    expect(_ids(lista), ['A']);
  });

  test('los nuevos van al final cuando la lista se ordena por llegada', () async {
    final l = ListaViva<_Cosa>(
      idDe: (c) => c.id,
      traer: srv.traer,
      nuevosAlFinal: true,
    );
    final f = l.cargar();
    await pumpEventQueue();
    await responder(0, const [_Cosa('a', 'A')]);
    await f;
    l.agregar(const _Cosa('local-1', 'N'));
    expect(_ids(l), ['A', 'N']);
    l.confirmarNuevo('local-1', const _Cosa('n', 'N'));
    expect(_ids(l), ['A', 'N']);
  });

  test('las peticiones de un mismo elemento salen en orden', () async {
    final orden = <String>[];
    final primera = Completer<void>();
    final a = lista.enFila('x', () async {
      orden.add('empieza 1');
      await primera.future;
      orden.add('termina 1');
      return 1;
    });
    final b = lista.enFila('x', () async {
      orden.add('empieza 2');
      return 2;
    });
    final c = lista.enFila('y', () async {
      orden.add('otra');
      return 3;
    });
    await pumpEventQueue();
    expect(orden, ['empieza 1', 'otra'], reason: 'la segunda espera a la primera');
    primera.complete();
    expect(await a, 1);
    expect(await b, 2);
    expect(await c, 3);
    expect(orden, ['empieza 1', 'otra', 'termina 1', 'empieza 2']);

    // Si la primera falla, la siguiente igual sale.
    final d = lista.enFila('z', () async => throw StateError('no'));
    final e = lista.enFila('z', () async => 'sigue');
    await expectLater(d, throwsStateError);
    expect(await e, 'sigue');
  });

  test('recortar deja los títulos largos legibles en un aviso', () {
    expect(recortar('Corto'), 'Corto');
    final largo = recortar('Un título muy largo que no cabe completo en el aviso de abajo');
    expect(largo.length, lessThanOrEqualTo(40));
    expect(largo.endsWith('…'), isTrue);
  });
}
