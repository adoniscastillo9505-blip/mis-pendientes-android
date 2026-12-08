# Mis Pendientes — Android

App de pendientes (Trabajo y Personal) con widget de pantalla de inicio.
Los datos viven en Supabase; la misma cuenta se usa en Windows.

- Cada push a `main` compila el APK en GitHub Actions y lo publica en **Releases**.
- `native/` contiene el widget (Kotlin + recursos); `tool/patch_android.py` lo integra
  en el proyecto que genera `flutter create`.
