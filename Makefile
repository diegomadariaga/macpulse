APP_NAME := MacPulse
APP_BUNDLE := build/$(APP_NAME).app

.DEFAULT_GOAL := help

.PHONY: help run dev run-release build build-debug install stop test format lint clean

help: ## Muestra los comandos disponibles
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2}'

run: build-debug stop ## Compila en debug, cierra instancia previa y abre la app
	@open "$(APP_BUNDLE)"
	@echo "✓ $(APP_NAME) abierta desde $(APP_BUNDLE)"

dev: build-debug stop ## Compila en debug y ejecuta en terminal (con logs, Ctrl+C para cerrar)
	@"$(APP_BUNDLE)/Contents/MacOS/$(APP_NAME)"

run-release: build stop ## Compila en release, cierra instancia previa y abre la app
	@open "$(APP_BUNDLE)"
	@echo "✓ $(APP_NAME) abierta en release desde $(APP_BUNDLE)"

build: ## Compila el bundle .app en modo release
	@./scripts/build_app.sh

build-debug: ## Compila el bundle .app en modo debug (más rápido)
	@./scripts/build_app.sh --debug

install: stop ## Compila en release e instala en /Applications/MacPulse.app
	@./scripts/build_app.sh --install

stop: ## Cierra cualquier instancia activa de MacPulse
	@pkill -x "$(APP_NAME)" 2>/dev/null || true

test: ## Ejecuta la suite de pruebas
	@./scripts/run_tests.sh

format: ## Formatea el código Swift
	@./scripts/format.sh

lint: ## Verifica el formato sin modificar archivos
	@./scripts/format.sh --check

clean: ## Limpia artefactos de compilación (build/ y .build/)
	@rm -rf build .build
	@echo "✓ Limpieza completada"
