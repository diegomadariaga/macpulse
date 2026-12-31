<div align="center">

# MacPulse

**Monitor nativo y ligero de sistema para macOS (Apple Silicon) en la barra de menú.**

Construido en **Swift 6 + SwiftUI** puro, sin dependencias externas ni necesidad de Xcode.

<p>
  <a href="README.md">English</a> · <strong>Español</strong>
</p>

<p>
  <a href="https://github.com/diegomadariaga/macpulse/releases/latest">
    <img src="https://img.shields.io/github/v/release/diegomadariaga/macpulse?style=flat-square&label=release&color=0A84FF" alt="Último Release" />
  </a>
  <a href="https://github.com/diegomadariaga/macpulse/releases">
    <img src="https://img.shields.io/github/downloads/diegomadariaga/macpulse/total?style=flat-square&color=30D158" alt="Descargas" />
  </a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-black?style=flat-square&logo=apple&logoColor=white" alt="macOS 14+ Apple Silicon" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6.0" />
  <a href="LICENSE">
    <img src="https://img.shields.io/github/license/diegomadariaga/macpulse?style=flat-square" alt="Licencia MIT" />
  </a>
</p>

<h3>
  <a href="https://github.com/diegomadariaga/macpulse/releases/latest/download/MacPulse.dmg">⬇️ Descargar MacPulse.dmg (Última versión)</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/diegomadariaga/macpulse/releases">Todas las versiones</a>
</h3>

</div>

<!--
### Capturas de pantalla
Agrega tus capturas en `docs/screenshots/` y descomenta este bloque:

<p align="center">
  <img src="docs/screenshots/popover.png" alt="Popover de MacPulse" width="420" />
  <img src="docs/screenshots/dashboard.png" alt="Vista detallada de MacPulse" width="420" />
</p>
-->

---

## Funcionalidades

- **Barra de menú configurable** — Muestra por defecto velocidad de red (`↓ / ↑`) y permite activar o desactivar `CPU%`, `GPU%`, `RAM%` y `SSD%` desde los ajustes del popover.
- **Ahorro inteligente** — Con el popover y la ventana detallada cerrados, solo muestrea las métricas visibles en la barra de menú.
- **Red** — Velocidad global de bajada/subida en vivo, gráfico histórico, desglose por interfaz activa (Wi-Fi, Ethernet, VPN), IP local y acumulados de sesión.
- **CPU y GPU** — Uso global y por núcleo (P-cores y E-cores en Apple Silicon), utilización de GPU (Dispositivo, Renderer, Tiler y VRAM en uso vía `IOKit`) y top procesos por CPU (solo lectura).
- **Memoria RAM** — Uso físico, desglose (Apps, Wired, Comprimida), Presión de memoria, Swap y top procesos por RAM (solo lectura).
- **Almacenamiento y escáner de disco** — Todos los volúmenes montados (interno + externos/USB con distinción de espacio purgable de macOS), actividad de lectura/escritura en vivo (MB/s), acceso rápido a Finder, expulsión segura de discos externos y **escáner bajo demanda de carpetas grandes** con navegación por breadcrumbs y borrado seguro a la Papelera.

---

## Requisitos

- **macOS 14.0 (Sonoma)** o superior
- **Apple Silicon** (`arm64`)
- **Sin dependencias externas** (AppKit, SwiftUI, IOKit y Network nativos)

---

## Instalación

### Opción 1: Descargar DMG (Recomendada)

1. Descarga el último **[MacPulse.dmg](https://github.com/diegomadariaga/macpulse/releases/latest/download/MacPulse.dmg)** desde [GitHub Releases](https://github.com/diegomadariaga/macpulse/releases).
2. Abre `MacPulse.dmg` y arrastra **MacPulse.app** a la carpeta **Aplicaciones**.
3. Abre **MacPulse** desde Aplicaciones o Spotlight.

> [!NOTE]
> **Primera apertura (aviso de Gatekeeper):** MacPulse usa firma *ad-hoc* y no está notarizada con cuenta de Apple Developer. Si macOS indica que no puede abrirse o que está dañada, quita el atributo de cuarentena desde Terminal:
>
> ```bash
> xattr -cr /Applications/MacPulse.app
> ```
>
> Como alternativa, intenta abrirla una vez y luego ve a **Ajustes del Sistema → Privacidad y seguridad → Abrir igualmente**.

### Opción 2: Compilar desde el código fuente

Solo necesitas **Xcode Command Line Tools** (no requiere instalar Xcode completo):

```bash
git clone https://github.com/diegomadariaga/macpulse.git
cd macpulse

# Ejecutar pruebas y verificación de sensores en vivo
./scripts/run_tests.sh

# Compilar MacPulse.app en ./build/MacPulse.app
./scripts/build_app.sh

# Compilar e instalar directamente en /Applications/MacPulse.app
./scripts/build_app.sh --install
```

---

## Privacidad y seguridad

- **Cero telemetría ni analíticas** — Nunca recopila métricas de uso, reportes de errores ni identificadores personales.
- **Actividad de red mínima y transparente** — La única conexión saliente a Internet es la comprobación opcional de nuevas versiones contra GitHub Releases (`api.github.com`), desactivable desde los ajustes del popover. Las actualizaciones descargadas exigen un checksum SHA-256 válido, verificación opcional de firma Ed25519 (cuando el build incluye clave pública) y `codesign --verify --deep --strict` antes de instalarse. Cuando el control remoto de Android TV / Google TV está activado, MacPulse se comunica únicamente dentro de tu red local (LAN).
- **Monitoreo de procesos de solo lectura** — Consulta el uso de CPU/RAM sin cerrar ni modificar procesos.
- **Limpieza segura** — El escáner de carpetas solo se ejecuta bajo demanda y envía los elementos borrados a la Papelera de macOS.
- Incluye el manifiesto estándar [`PrivacyInfo.xcprivacy`](Sources/MacPulse/Resources/PrivacyInfo.xcprivacy) con las declaraciones de `UserDefaults`, `DiskSpace` y `FileTimestamp`.

---

## Estructura del proyecto

```text
macpulse/
├── Sources/
│   ├── MacPulseCore/   # Monitores de sistema (CPU, GPU, RAM, Red, Almacenamiento), modelos y estado
│   └── MacPulse/       # Punto de entrada SwiftUI, barra de menú y vistas
├── Tests/
│   └── MacPulseTests/  # Pruebas unitarias y de sensores
└── scripts/
    ├── run_tests.sh    # Ejecuta pruebas y verificación de sensores en vivo
    ├── build_app.sh    # Compila y opcionalmente instala MacPulse.app
    └── release.sh      # Empaqueta MacPulse.dmg y publica un Release en GitHub
```

---

## Publicar versiones (Mantenedores)

Los releases se gestionan con **[Release Please](https://github.com/googleapis/release-please)** mediante [`.github/workflows/release.yml`](.github/workflows/release.yml):

1. Mergea tus PRs a `main` usando **Conventional Commits** (`feat:`, `fix:`, `perf:`, `refactor:`, o `BREAKING CHANGE:` / `type!:`).
2. Release Please abre y actualiza automáticamente un único **Release PR** (`chore(main): release X.Y.Z`) que acumula todos los cambios en `CHANGELOG.md` y calcula el siguiente SemVer.
3. Mientras ese PR siga abierto no se publica nada. Cuando decidas lanzar la versión, **mergea el Release PR**: GitHub Actions ejecutará las pruebas en `macos-15`, empaquetará `MacPulse.dmg` y `MacPulse.zip` con checksums SHA-256, los subirá al release y lo publicará de forma atómica.
4. También puedes probar o empaquetar un release localmente con `./scripts/release.sh`:

```bash
# Probar todo localmente (tests + build release + DMG) sin subir nada
./scripts/release.sh 1.0.0 --dry-run

# Release manual desde local (requiere `gh` CLI autenticado)
./scripts/release.sh 1.0.0
```

---

## Contribuir

Issues y pull requests son bienvenidos. Antes de abrir un PR, asegúrate de que `./scripts/run_tests.sh` pase localmente.

## Licencia

Distribuido bajo la [Licencia MIT](LICENSE).
