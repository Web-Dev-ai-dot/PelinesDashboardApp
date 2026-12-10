# Persistencia de sesión administrativa

En iOS y Android, Supabase Flutter conserva el JSON de sesión en almacenamiento
seguro del dispositivo. En la primera apertura con esta versión, la app copia
la sesión de SharedPreferences y verifica la copia antes de retirar el dato
anterior. El identificador de almacenamiento distingue los proyectos. Android
excluye del respaldo y la transferencia los archivos del almacén criptográfico.

Al abrir, la app verifica el perfil administrativo antes de habilitar el
dashboard, las alertas y la autoimpresión. El SDK conserva su renovación
automática y comparte la recuperación de tokens con el cliente existente.
Si falla la verificación temporalmente, **Verificar sesión** permite reintentar
o cerrar sesión. Un 403 de una operación conserva la sesión. Si el perfil
canónico confirma que se perdió el rol administrativo o Supabase confirma que
la sesión expiró, la app vuelve al login. Al cerrar sesión sin conexión se borra
la sesión local. La revocación remota requiere conexión.

## Configuración remota por confirmar

En Authentication → Sessions del proyecto Supabase, comprobar la duración
máxima de sesión (Time-box), el límite de inactividad y si está habilitada la
sesión única por usuario. Revisar también la vigencia del JWT y la política de
rotación y reutilización del refresh token. La persistencia depende de que el
servidor siga admitiendo la sesión y de que el almacenamiento se conserve.
https://supabase.com/docs/guides/auth/sessions

## Validación en dispositivos de prueba

1. Iniciar sesión con una cuenta administrativa de prueba. Cerrar y abrir la
   app. Reiniciar el equipo, desbloquearlo y comprobar que se restaura el acceso.
2. Instalar una actualización sobre la versión anterior con la misma identidad
   y firma, sin desinstalar. Comprobar que restaura la sesión previa.
3. Abrir sin conexión. Verificar que se conserva la sesión y que las operaciones
   protegidas permanecen bloqueadas. Recuperar la conexión y reintentar.
4. Cerrar sesión, cerrar y abrir la app, e iniciar sesión con otra cuenta de
   prueba. Comprobar que solo aparecen sus datos y sucursales.
