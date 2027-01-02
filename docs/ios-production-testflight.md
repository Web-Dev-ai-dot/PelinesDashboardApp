# Pelines Admin · TestFlight interno

El workflow prepara **1.0.5 (16)** para `com.tkr.pelinesadmin`. El build 10 se exportó para pruebas internas únicamente. Antes de iniciar, verifica en App Store Connect que el 16 siga libre.

En el proyecto existente de Codemagic, verifica el perfil App Store y el certificado Apple Distribution vigentes para el equipo `B4YBH74VKG`. Conserva el grupo `apple_upload` y su cuenta autorizada. Configura estas variables de aplicación en `pelines_production`.

| Variable | Valor |
|---|---|
| `PELINES_PRODUCTION_SUPABASE_ANON_KEY` | Clave cliente **Secret** del proyecto de producción. El workflow rechaza claves secretas y JWT distintos de `anon` del proyecto. |

En Codemagic elige **Start new build**, la rama `release/pelines-admin-1.0.5-build-16` y el workflow `ios-production-testflight`. La versión y el número ya están en `codemagic.yaml`. El workflow registra el SHA y los destinos de producción, pasa los defines al build iOS y valida el bundle y la firma. Tras comprobar la versión y el build dentro del IPA y validarlo con Apple, lo sube automáticamente con `altool` y el grupo existente `apple_upload`.

En App Store Connect, abre **Pelines Admin → TestFlight → Internal Testing** y verifica que el grupo autorizado tenga distribución automática. Apple procesa la carga antes de hacerla disponible. Si requiere información adicional, resuélvela en el build en App Store Connect. El IPA se exporta para App Store Connect con la opción de pruebas exclusivamente internas desactivada. Puedes probar el mismo build con el grupo interno y seleccionarlo más adelante para revisión pública. La revisión pública se inicia por separado en App Store Connect.

El proyecto apunta a iOS 15. El paquete nativo de almacenamiento seguro fijado por `pubspec.lock` admite iOS 13 y se resuelve mediante SwiftPM. La app usa el grupo privado de Keychain que corresponde a su identidad de firma. El workflow comprueba que el IPA exportado contenga Work Sans y el WAV de alertas antes de subirlo.


## Prueba física del build instalado

1. Actualiza desde el build anterior sin desinstalar, con una sesión de prueba iniciada. Comprueba que abre la sucursal correcta sin pedir credenciales, cierra y vuelve a abrir la app y repite después de reiniciar y desbloquear el dispositivo. Para probar la recuperación, abre sin conexión, recupera la red y reintenta la verificación.
2. En **Mi perfil → Alertas de pedidos → Probar sonido**, escucha el aviso con el modo silencio activado y desactivado. Mantén la app en primer plano, sube el volumen del dispositivo y verifica la salida de audio seleccionada.
3. Con pedidos autorizados de prueba, recibe una orden autoaceptada. Verifica el sonido, el estado **Aceptada automáticamente**, **Ver pedido** y el cierre del aviso. Recibe varias consecutivas mientras hay una decisión manual abierta. Comprueba que cada aviso suena y que ninguno desplaza la decisión manual. En el aviso **Requiere aceptación**, comprueba que aceptar y rechazar se distinguen y conservan sus confirmaciones.
4. Usa **Test Print** en la Epson TM-m30II. Verifica el logo, acentos, recuadro PAID, marca TEST y pago simulado. Repite con un pedido completo y uno largo para comprobar continuidad, contraste, alineación, velocidad, avance y corte.
5. Mantén una sola tablet de autoimpresión por sucursal, con sesión iniciada y la app en primer plano. Confirma los tipos activos y la fecha de activación. Comprueba ASAP pagado y confirmado, programado en su ventana de 30 minutos y catering una sola vez. Repite refrescos y reconecta. Comprueba que autoimpresión e impresión manual no duplican el trabajo inicial. Contrasta cada estado **Submitted** con el papel y usa el diagnóstico para distinguir exclusiones de fallos.
6. Comprueba que un reembolso total admite impresión manual con REFUNDED / REEMBOLSADO, sin PAID y sin impresión automática. Luego cierra sesión explícitamente, vuelve a abrir y comprueba que aparece el login y que se detienen alertas e impresión automática.


## Pendiente antes de publicar

En el iPad del restaurante queda pendiente comprobar que el sonido se oye físicamente y que se mezcla con la música cuando la salida seleccionada es Bluetooth. Ejecuta **Probar sonido** y una orden de cada tipo primero por la salida integrada, luego con música en Bluetooth y otra vez al volver al primer plano. Registra la salida seleccionada y si se oyó cada aviso. Las pruebas de Dart verifican la recuperación cuando el canal nativo no responde.

En un pedido con reembolso parcial cuyo estado sigue siendo paid, el ticket mantiene PAID / PAGADO y usa el total original como Amount Paid. Queda pendiente reflejar el importe devuelto y aclarar el estado del pago antes de la publicación pública.
