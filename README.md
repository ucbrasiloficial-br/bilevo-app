# BILEVO

Plataforma brasileira de descoberta e venda de ingressos para festas, shows, festivais, esportes, teatro e outros eventos.

## Aplicativo Android

Projeto Flutter. A primeira entrega implementa a experiência inicial do comprador com dados demonstrativos locais. Integrações reais de autenticação, banco de dados, pagamentos e validação de ingressos serão adicionadas em etapas posteriores.

## Compilar localmente

```bash
flutter pub get
flutter analyze
flutter build apk --release
```

## APK pelo GitHub Actions

Acesse **Actions**, execute o workflow **BILEVO Android APK** e baixe o artefato `bilevo-android-release` ao final da execução.

## Segurança e produção

Não inserir chaves privadas no aplicativo. Pagamentos, emissão definitiva de ingressos, estoque e validação de QR Code deverão ser confirmados por serviços de backend.
