# Ticket térmico raster

El renderer compone el recibo con Work Sans, ya incluida en la aplicación bajo SIL OFL. El archivo de glifos y sus métricas se pueden regenerar con Python y Pillow desde la raíz mediante `python tool/generate_thermal_glyphs.py`. Los glifos se rasterizan al tamaño final en puntos.

La Epson TM-m30II imprime a 203 dpi. Los perfiles usan 576 puntos en 80 mm en modo estándar y 420 en 58 mm. Las filas de 58 mm incluyen cuatro bits blancos de relleno para completar el último byte. El renderer emite bloques GS v 0 de hasta 128 filas, con un búfer de dibujo de hasta 9 KiB. El adaptador TCP sigue recibiendo el trabajo completo. Los bloques van consecutivos, con avance y corte parcial al final.

Las vistas previas se reconstruyen uniendo las filas de esos bloques. Incluyen la tipografía rasterizada del trabajo, el logo y la banda. Para la prueba física, confirma el modo del papel, márgenes, alineación, acentos, densidad de la banda, continuidad entre bloques y corte. Prueba también la velocidad y la entrega de un pedido largo. El reembolso parcial sigue pendiente por separado.
