# Настройка сервера WCalendar

Сервер нужен для аккаунтов, синхронизации между устройствами, общих (семейных) календарей,
приглашений по email и импорта из Google Календаря. Без сервера приложение работает на одном
устройстве.

Состав (всё в Docker, файл `infra/docker-compose.yml`):

| Контейнер | Что делает |
|---|---|
| `db` | PostgreSQL 16, все данные. Том `wcalendar_pgdata`. |
| `api` | API WCalendar (ASP.NET Core). Слушает только `127.0.0.1:8080`. |
| `caddy` | HTTPS (сертификат Let's Encrypt автоматически), отдаёт веб-версию и проксирует `/api/*`. Профиль `proxy`. |

Наружу открыты только порты 80 и 443 (Caddy). API и база в интернет не смотрят.

---

## 1. Что понадобится

- **Сервер (VPS)** с Linux: 1 vCPU, 1–2 ГБ RAM, 10+ ГБ диска хватает семье с запасом.
  Инструкция проверялась для Ubuntu 24.04 / Debian 12.
- **Домен или поддомен**, например `calendar.example.ru`. Без домена HTTPS не получить, а
  приложения работают только по HTTPS (кроме локальной сети для тестов).
- **Почтовый ящик для отправки писем (SMTP)**: подтверждение email, сброс пароля, приглашения.
  Подойдёт Яндекс, Mail.ru, Gmail (пароль приложения) или любой SMTP-сервис.
- (Необязательно) **аккаунт Google Cloud** — только для импорта из Google Календаря.

## 2. DNS

У регистратора домена создайте запись:

```
calendar.example.ru.   A      <IPv4 сервера>
calendar.example.ru.   AAAA   <IPv6 сервера>   ; только если у сервера есть IPv6
```

Проверка (через несколько минут): `dig +short calendar.example.ru` должен вернуть IP сервера.

## 3. Подготовка сервера

Подключитесь по SSH и выполните:

```bash
# Обновления и автоматическая установка исправлений безопасности
sudo apt update && sudo apt -y upgrade
sudo apt -y install ca-certificates curl unzip unattended-upgrades
sudo dpkg-reconfigure -plow unattended-upgrades

# Docker (официальный репозиторий)
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker "$USER"     # затем выйдите из SSH и зайдите снова

# Файрвол: только SSH, HTTP и HTTPS
sudo apt -y install ufw
sudo ufw allow OpenSSH
sudo ufw allow 80/tcp
sudo ufw allow 443/tcp
sudo ufw allow 443/udp              # HTTP/3
sudo ufw enable
```

Проверьте: `docker compose version` показывает версию 2.x.

> Docker публикует порты в обход ufw, поэтому в `docker-compose.yml` API привязан к
> `127.0.0.1` — не меняйте это на `0.0.0.0`.

## 4. Файлы сервера

### Вариант А (рекомендуется): готовый архив и образ из релиза

На странице [Releases](https://github.com/Wikaar/WCalendar/releases) у каждой версии есть:
- `wcalendar-server-X.Y.Z.tar.gz` — `docker-compose.yml`, `Caddyfile`, `.env.example`,
  `backup.sh`, `restore.sh` и эта инструкция;
- `wcalendar-web-X.Y.Z.zip` — веб-версия приложения.

Образ API публикуется в GitHub Container Registry: `ghcr.io/wikaar/wcalendar-api:X.Y.Z`.

```bash
sudo mkdir -p /opt/wcalendar && sudo chown "$USER" /opt/wcalendar && cd /opt/wcalendar
V=0.6.0   # нужная версия
curl -fLO https://github.com/Wikaar/WCalendar/releases/download/v$V/wcalendar-server-$V.tar.gz
tar -xzf wcalendar-server-$V.tar.gz --strip-components=1
curl -fLO https://github.com/Wikaar/WCalendar/releases/download/v$V/wcalendar-web-$V.zip
mkdir -p web && unzip -q -o wcalendar-web-$V.zip -d web
cp .env.example .env && chmod 600 .env
```

В `.env` из архива уже прописан `WCALENDAR_API_IMAGE=ghcr.io/wikaar/wcalendar-api:X.Y.Z`.

> **Владельцу репозитория, один раз:** новый пакет в GHCR по умолчанию приватный. Откройте
> GitHub → профиль → Packages → `wcalendar-api` → Package settings → Change visibility →
> **Public**. Иначе `docker compose pull` на сервере ответит `unauthorized` (или выполните на
> сервере `docker login ghcr.io` с токеном, у которого есть право `read:packages`).

### Вариант Б: из исходников

```bash
sudo apt -y install git
git clone https://github.com/Wikaar/WCalendar.git /opt/wcalendar-src
cd /opt/wcalendar-src/infra
cp .env.example .env && chmod 600 .env
# веб-версию всё равно возьмите из релиза:
mkdir -p web && curl -fL -o /tmp/web.zip \
  https://github.com/Wikaar/WCalendar/releases/download/v0.6.0/wcalendar-web-0.6.0.zip \
  && unzip -q -o /tmp/web.zip -d web
```

Образ API соберётся из `apps/server` при первом запуске (`--build`). Дальше по инструкции
каталог `infra` этого клона играет роль `/opt/wcalendar`.

## 5. Настройка `.env`

Откройте `nano .env` и заполните. Секреты генерируйте так (только буквы и цифры, без
символов, которые ломают строку подключения):

```bash
openssl rand -hex 32    # для POSTGRES_PASSWORD
openssl rand -hex 48    # для JWT_SIGNING_KEY
```

| Переменная | Что указать |
|---|---|
| `POSTGRES_PASSWORD` | Случайная строка (см. выше). Меняется только вместе с базой. |
| `JWT_SIGNING_KEY` | Случайная строка ≥ 32 символов. Смена ключа разлогинит все устройства. |
| `PUBLIC_BASE_URL` | `https://calendar.example.ru` — адрес, который откроется из писем. |
| `WCALENDAR_DOMAIN` | `calendar.example.ru` — для сертификата Caddy. |
| `FORWARDED_HEADERS` | **`true`** при работе через Caddy, иначе ограничения частоты запросов будут считать всех пользователей одним адресом. |
| `SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_FROM`, `SMTP_SECURITY` | Почта, примеры ниже. Без `SMTP_HOST` письма не отправляются (в логе будет «skipped»). |
| `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET` | Только для импорта из Google (раздел 9). |
| `AUTH_RATE_LIMIT_PER_MINUTE` | Попыток входа/регистрации/сброса с одного IP в минуту (10). |
| `API_RATE_LIMIT_PER_MINUTE` | Запросов одного пользователя в минуту (600). |
| `INVITATIONS_PER_HOUR` | Писем-приглашений от одного пользователя в час (30). |
| `WCALENDAR_API_IMAGE` | Образ API; в варианте А уже указан. |
| `API_LOCAL_PORT` | Локальный порт API (8080), если занят. |

Примеры SMTP:

```dotenv
# Яндекс (нужен «пароль приложения»: id.yandex.ru → Безопасность → Пароли приложений)
SMTP_HOST=smtp.yandex.ru
SMTP_PORT=465
SMTP_USERNAME=calendar@yandex.ru
SMTP_PASSWORD=пароль-приложения
SMTP_FROM=WCalendar <calendar@yandex.ru>
SMTP_SECURITY=Auto

# Mail.ru (пароль для внешнего приложения в настройках безопасности)
SMTP_HOST=smtp.mail.ru
SMTP_PORT=465

# Gmail (включите двухэтапную проверку и создайте пароль приложения)
SMTP_HOST=smtp.gmail.com
SMTP_PORT=587
```

`SMTP_FROM` должен совпадать с ящиком `SMTP_USERNAME`, иначе почтовик отклонит письмо.

## 6. Запуск

```bash
cd /opt/wcalendar
docker compose --profile proxy pull          # вариант А
docker compose --profile proxy up -d         # вариант Б: добавьте --build
docker compose ps                            # db, api — healthy; caddy — running
```

Проверка:

```bash
curl -fsS https://calendar.example.ru/api/v1/health/ready   # ответ: Healthy
docker compose logs -f api                                   # логи API (Ctrl+C — выход)
docker compose logs caddy | grep -i certificate              # получение сертификата
```

Откройте `https://calendar.example.ru` в браузере — должна открыться веб-версия WCalendar.

Миграции базы применяются автоматически при старте API (`MIGRATE_ON_STARTUP=true`).

## 7. Первый вход и семья

1. В приложении (Android, Windows или веб): **Настройки → Аккаунт и синхронизация → Войти**.
2. Адрес сервера: `calendar.example.ru` (https добавится сам). Нажмите «Создать аккаунт».
3. Подтвердите email по ссылке из письма — без этого нельзя приглашать и принимать приглашения.
4. Если на устройстве уже были события, выберите «Объединить с аккаунтом».
5. Остальные члены семьи создают свои аккаунты на том же сервере и подтверждают email.
6. **Общие календари → календарь → Пригласить**: email и роль («Редактор» меняет события,
   «Читатель» только смотрит). Приглашённый увидит приглашение в разделе «Общие календари».

Регистрация открыта для всех, кто знает адрес сервера. Ограничения частоты защищают от
перебора паролей, но не держите адрес в публичных местах.

## 8. Резервные копии

Скрипты лежат рядом с `docker-compose.yml`.

```bash
./backup.sh                          # → backups/wcalendar-ГГГГММДД-ЧЧММСС.dump
BACKUP_KEEP=30 ./backup.sh           # хранить 30 последних (по умолчанию 14)
```

Ежедневно по расписанию (`crontab -e`):

```cron
17 3 * * * cd /opt/wcalendar && ./backup.sh >> backups/backup.log 2>&1
```

**Копии на том же сервере не спасут при его потере.** Копируйте `backups/` в другое место,
например через `rclone` в облако или `scp` на домашний компьютер:

```bash
# на домашнем компьютере, раз в день
rsync -a user@calendar.example.ru:/opt/wcalendar/backups/ ~/wcalendar-backups/
```

Храните отдельно и файл `.env`: без `JWT_SIGNING_KEY` восстановление сработает, но всем
придётся войти заново; без `POSTGRES_PASSWORD` новая база создастся с новым паролем — это
нормально.

Восстановление (заменяет **все** текущие данные):

```bash
./restore.sh backups/wcalendar-20261203-031700.dump
```

Скрипт остановит API, пересоздаст базу, загрузит дамп и запустит API. Проверка восстановления
выполняется в CI на каждом изменении (`infra/test-backup-restore.sh`); раз в несколько
месяцев проверьте и сами на тестовой машине.

Перенос на новый сервер: настройте новый сервер по разделам 3–6, скопируйте дамп и `.env`,
выполните `./restore.sh`, затем переключите DNS.

## 9. Импорт из Google Календаря (необязательно)

1. Откройте [Google Cloud Console](https://console.cloud.google.com/) и создайте проект
   (например, «WCalendar»).
2. **APIs & Services → Library** → найдите **Google Calendar API** → Enable.
3. **APIs & Services → OAuth consent screen** (Google Auth Platform):
   - тип пользователей **External**;
   - название приложения, ваш email;
   - Scopes: добавьте `https://www.googleapis.com/auth/calendar.readonly`;
   - **Audience → Test users**: добавьте Google-аккаунты членов семьи (до 100). В режиме
     Testing проходить проверку Google не нужно; при входе Google покажет предупреждение
     «приложение не проверено» → «Продолжить».
4. **APIs & Services → Credentials → Create credentials → OAuth client ID**:
   - Application type: **Web application**;
   - Authorized redirect URIs: `https://calendar.example.ru/api/v1/imports/google/callback`
     (точно как `PUBLIC_BASE_URL` + путь, без слеша в конце).
5. Скопируйте Client ID и Client secret в `.env`:
   ```dotenv
   GOOGLE_CLIENT_ID=1234567890-abc.apps.googleusercontent.com
   GOOGLE_CLIENT_SECRET=GOCSPX-...
   ```
6. Примените: `docker compose --profile proxy up -d`.

В приложении: **Настройки → Импорт и экспорт → Импорт из Google Календаря**. Доступ только
на чтение, действует час и не сохраняется; повторный импорт обновляет события, а не
дублирует их.

## 10. Обновление сервера

Перед обновлением сделайте `./backup.sh`.

Вариант А:

```bash
cd /opt/wcalendar
V=0.7.0
sed -i "s|^WCALENDAR_API_IMAGE=.*|WCALENDAR_API_IMAGE=ghcr.io/wikaar/wcalendar-api:$V|" .env
curl -fLO https://github.com/Wikaar/WCalendar/releases/download/v$V/wcalendar-web-$V.zip
rm -rf web && mkdir web && unzip -q wcalendar-web-$V.zip -d web
docker compose --profile proxy pull && docker compose --profile proxy up -d
```

Если в заметках к версии сказано, что изменились `docker-compose.yml` или `Caddyfile`, возьмите
их из нового `wcalendar-server-X.Y.Z.tar.gz` (ваш `.env` при этом не трогайте).

Вариант Б: `git pull`, обновите `web/`, затем `docker compose --profile proxy up -d --build`.

Миграции базы применяются при старте. Откат версии API назад после миграции не
поддерживается — для отката восстановите бэкап, сделанный перед обновлением.

Устаревшие образы: `docker image prune`.

## 11. Обслуживание и проверка

```bash
docker compose ps                         # состояние
docker compose logs --since 1h api        # логи API за час
docker compose restart api                # перезапуск API
df -h /var/lib/docker                     # место на диске
docker system df                          # сколько занимает Docker
```

Внешний мониторинг (UptimeRobot и т. п.) можно направить на
`https://calendar.example.ru/api/v1/health/ready`.

## 12. Безопасность — что уже сделано и что сделать вам

Сделано в WCalendar:
- HTTPS с автоматическим обновлением сертификата; HSTS, CSP и другие заголовки (Caddyfile);
- API и база не доступны из интернета; пароли — Argon2id; токены обновления хранятся
  только как хэш, на устройствах — в системном хранилище ключей;
- ограничения частоты: вход/регистрация (по IP), все запросы и приглашения (по пользователю);
- приглашение принимается только аккаунтом с подтверждённым приглашённым email.

Сделайте сами:
- вход по SSH только по ключу (`PasswordAuthentication no` в `/etc/ssh/sshd_config`);
- `chmod 600 .env`, не публикуйте его и не коммитьте;
- регулярно обновляйте систему (unattended-upgrades) и WCalendar;
- храните бэкапы вне сервера (раздел 8).

## 13. Частые проблемы

| Симптом | Причина и решение |
|---|---|
| Caddy не получает сертификат | DNS ещё не указывает на сервер, или закрыт порт 80/443 (ufw, файрвол хостинга). Проверьте `dig` и `docker compose logs caddy`. |
| Браузер показывает пустую страницу | Не распакована веб-версия в `web/` (должен быть `web/index.html`). |
| Письма не приходят | `SMTP_HOST` пуст (в логе API «skipped»), неверный пароль приложения, `SMTP_FROM` не совпадает с ящиком. Смотрите `docker compose logs api | grep -i smtp`. Проверьте папку «Спам». |
| Ссылка из письма ведёт не туда | Исправьте `PUBLIC_BASE_URL`, затем `docker compose up -d`. |
| `docker compose pull`: unauthorized | Пакет `wcalendar-api` в GHCR приватный — см. раздел 4. |
| В приложении у всех «Сеанс завершён. Войдите снова…» | Сменился `JWT_SIGNING_KEY` или восстановлен старый бэкап — войдите заново. |
| Ошибка 429 | Сработало ограничение частоты; подождите минуту. Если за одним IP много людей и включён Caddy, проверьте `FORWARDED_HEADERS=true`. |
| Google: `redirect_uri_mismatch` | Redirect URI в Google Cloud не совпадает с `PUBLIC_BASE_URL` + `/api/v1/imports/google/callback`. |
| Google: «Импорт из Google не настроен» | Не заданы `GOOGLE_CLIENT_ID`/`GOOGLE_CLIENT_SECRET`, или API не перезапущен после правки `.env`. |
| Google: «access_denied» | Аккаунт не добавлен в Test users (раздел 9, шаг 3). |
| Устройство было офлайн больше 90 дней | Приложение само скачает все данные заново; несинхронизированные изменения сохранятся. |

## 14. Локальная проверка без домена

Для теста на своём компьютере без HTTPS:

```bash
cd infra && cp .env.example .env
# задайте POSTGRES_PASSWORD, JWT_SIGNING_KEY, PUBLIC_BASE_URL=http://localhost:8080
docker compose up -d --build
curl http://127.0.0.1:8080/api/v1/health/ready
```

В приложении укажите адрес `http://127.0.0.1:8080` (или IP компьютера в локальной сети).
Для настоящего использования нужен домен и профиль `proxy`.
