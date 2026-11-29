import 'package:flutter_test/flutter_test.dart';
import 'package:erp_ensilados_santa_cruz/core/almacenamiento/almacen_local.dart';
import 'package:erp_ensilados_santa_cruz/core/errores/errores.dart';
import 'package:erp_ensilados_santa_cruz/features/seguridad_accesos/data/pin_local.dart';
import 'package:erp_ensilados_santa_cruz/features/seguridad_accesos/domain/perfil.dart';
import 'package:erp_ensilados_santa_cruz/features/seguridad_accesos/domain/roles_y_permisos.dart';

void main() {
  group('RF-04 Revocación inmediata de sesión y seguridad de accesos', () {
    test('PinLocal.borrarTodoAccesoLocal elimina PIN, credenciales offline y perfil en caché', () async {
      final almacen = AlmacenSeguro.enMemoria();
      final pin = PinLocal(almacen);
      const perfil = Perfil(
        id: 'u1',
        nombre: 'OPERADOR PRUEBA',
        correo: 'operador@ensilados.com',
        ci: '7654321',
        rol: Rol.operadorCentro,
        sedeId: 's1',
        sede: 'Planta Warnes',
        sedeTipo: 'planta',
        debeCambiarClave: false,
        parametros: {},
      );

      // Guardar PIN y credenciales offline
      await pin.configurar(perfil, '1234');
      await pin.guardarCredencialesOffline(perfil, 'ClaveSegura123!');

      expect(await pin.tienePin('u1'), isTrue);
      expect(await pin.perfilGuardado(), isNotNull);
      expect(await pin.verificarCredencialesOffline('7654321', 'ClaveSegura123!'), isNotNull);

      // Cuando la sesión o el acceso es revocado
      await pin.borrarTodoAccesoLocal();

      // Ningún acceso local offline debe persistir
      expect(await pin.tienePin('u1'), isFalse);
      expect(await pin.perfilGuardado(), isNull);
      expect(await pin.verificarCredencialesOffline('7654321', 'ClaveSegura123!'), isNull);
    });

    test('Traducción de errores de sesión revocada', () {
      final e401 = traducirError('JWT expired', codigo: '401');
      expect(e401.codigo, 'sesion');
      expect(e401.mensaje, contains('sesión venció'));

      final ePerm = traducirError('Sesión no válida.', codigo: '42501');
      expect(ePerm.prohibido, isTrue);
      expect(ePerm.mensaje, 'Sesión no válida.');
    });
  });
}
