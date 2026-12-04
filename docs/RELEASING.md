# Выпуск версий и обновление приложения

## Как это работает
1. Выпуск версии = тег `vX.Y.Z` в git. Workflow `.github/workflows/release.yml` собирает
   подписанный APK для Android и установщик для Windows и публикует их в GitHub Releases.
2. Приложение (Android, Windows) при запуске и по кнопке «Проверить обновления» в
   «Настройках» читает `https://api.github.com/repos/<owner>/<repo>/releases/latest`.
   Если там версия новее установленной, предлагает «Обновить».
3. Android: APK скачивается, проверяются размер и SHA-256, открывается системный
   установщик. Данные приложения сохраняются.
4. Windows: скачивается `wcalendar-X.Y.Z-windows-setup.exe`, запускается в тихом режиме,
   закрывает приложение, ставит новую версию на место старой и запускает её.
5. Web: в релизе есть `wcalendar-web-X.Y.Z.zip`. Распакуйте его в `infra/web` на сервере
   (Caddy отдаёт эту папку, см. `infra/Caddyfile`); браузеры получат новую версию при
   обновлении страницы. Ссылки из писем (`/verify-email`, `/reset-password`) открывают
   эту веб-версию, поэтому `PUBLIC_BASE_URL` должен указывать на адрес Caddy.
   ```bash
   cd infra && rm -rf web && mkdir web && unzip -q /путь/к/wcalendar-web-X.Y.Z.zip -d web
   ```

6. Сервер: релиз публикует образ API `ghcr.io/<owner>/wcalendar-api:X.Y.Z` (и `latest`) и
   прикладывает `wcalendar-server-X.Y.Z.tar.gz` — compose, Caddyfile, `.env.example`, скрипты
   бэкапа и `docs/SERVER_SETUP.md`. Установка и обновление сервера — в `docs/SERVER_SETUP.md`.
   Один раз после первого выпуска сделайте пакет `wcalendar-api` публичным (GitHub →
   Packages → wcalendar-api → Package settings → Change visibility → Public).

Репозиторий должен быть публичным: приложение скачивает релизы без авторизации.
Сборки для разработки (без `--dart-define=WCAL_UPDATE_REPO=...`) обновления не проверяют.

## Однократная настройка: ключ подписи Android
Android ставит новую версию поверх старой, только если обе подписаны одним ключом.
**Потеря ключа = обновления перестанут устанавливаться.** Храните копию в менеджере паролей.

В репозитории: Settings → Secrets and variables → Actions → New repository secret:
- `ANDROID_KEYSTORE_BASE64` — содержимое файла `ANDROID_KEYSTORE_BASE64.txt`;
- `ANDROID_KEYSTORE_PASSWORD` — содержимое файла `ANDROID_KEYSTORE_PASSWORD.txt`.

Без этих секретов выпуск завершится ошибкой (специально, чтобы не опубликовать APK
с чужой подписью).

## Необязательно: вход через Google
Секреты `WCAL_GOOGLE_CLIENT_ID` и `WCAL_GOOGLE_CLIENT_SECRET` включают кнопку «Войти
через Google» в сборках Android и Windows. Без них кнопка скрыта, а выпуск проходит
как обычно. Настройка описана в `docs/GOOGLE_SIGN_IN.md`.

## Выпустить версию
1. Поднимите `version:` в `apps/client/pubspec.yaml` (для порядка; номер берётся из имени версии).
2. Запустите выпуск одним из способов:
   - **Ветка (так выпускает Claude из облачной сессии):** добавьте файл
     `docs/release-notes/v0.2.0.md` с текстом «Что нового» и отправьте ветку
     `release/v0.2.0`. Workflow сам создаст тег `v0.2.0`.
     ```bash
     git push origin HEAD:release/v0.2.0
     ```
   - **Тег (со своего компьютера):** текст тега станет «Что нового».
     ```bash
     git tag -a v0.2.0 -m "Что нового: ..."
     git push origin v0.2.0
     ```
3. Через ~15 минут релиз появится на странице Releases, и приложения предложат обновиться.

Правила: только версии вида `X.Y.Z` (без `-beta`); каждая новая версия больше предыдущей;
одну и ту же версию нельзя выпустить дважды.

## Первая установка
- Android: скачайте `wcalendar-X.Y.Z.apk` со страницы Releases на телефоне и откройте.
  Android попросит разрешить установку из браузера/файлового менеджера.
- Windows: скачайте и запустите `wcalendar-X.Y.Z-windows-setup.exe`. Права администратора
  не нужны. SmartScreen покажет «Неизвестный издатель» → «Подробнее» → «Выполнить в любом
  случае» (установщик не подписан сертификатом издателя).
