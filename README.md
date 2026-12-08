# MacPulse

Monitor nativo de sistema para macOS (Apple Silicon) en la barra de menú, construido en **Swift 6 + SwiftUI** sin dependencias externas ni necesidad de Xcode.

## Funcionalidades

- **Barra de menú configurable**: muestra por defecto velocidad de red (`↓ / ↑`) y permite activar/desactivar `CPU%`, `GPU%`, `RAM%` y `SSD%` desde los ajustes del popover.
- **Ahorro inteligente**: con el popover y la ventana detallada cerrados, solo muestrea las métricas visibles en la barra de menú.
- **Red**: velocidad global de bajada/subida en vivo, gráfico histórico, desglose por interfaz activa (Wi-Fi, Ethernet, VPN), IP local y acumulados de sesión.
- **CPU y GPU**: uso global y por núcleo (P-cores y E-cores en Apple Silicon), utilización de GPU (Dispositivo, Renderer, Tiler y VRAM en uso vía IOKit) y top procesos por CPU (solo lectura).
- **Memoria RAM**: uso físico, desglose (Apps, Wired, Comprimida), Presión de memoria, Swap y top procesos por RAM (solo lectura).
- **Almacenamiento**: todos los volúmenes montados (interno + externos/USB con distinción de espacio purgable de macOS), actividad de lectura/escritura en vivo (MB/s), acceso a Finder, expulsión de discos externos y **escáner bajo demanda de carpetas grandes** con navegación por breadcrumbs y borrado seguro a la Papelera.

## Compilar e instalar

```bash
# Ejecutar pruebas y verificación de sensores en vivo
./scripts/run_tests.sh

# Compilar MacPulse.app en ./build/MacPulse.app
./scripts/build_app.sh

# Compilar e instalar directamente en /Applications/MacPulse.app
./scripts/build_app.sh --install
```
