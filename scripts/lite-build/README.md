# Сборка облегчённого `goose.exe` из исходников

Скрипты собирают облегчённый бинарник `goose` из исходников, оставляя только нужные драйверы баз данных.

Собранные бинарники в репозиторий не коммитятся. По умолчанию скрипты создают в текущем каталоге файл `goose-<drivers>-<os>-<arch>` (для `windows` — с суффиксом `.exe`), например `./goose-postgres-windows-amd64.exe`. Имена `./goose.exe` или `./goose` получаются при передаче `--out` / `-OutFile`.

## Замер на `pressly/goose v3.30.2` (`windows/amd64`)

| Сборка | Размер | Разница |
|---|---:|---:|
| Официальный релиз `goose_windows_x86_64.exe` (все драйверы) | **42.04 MiB** | базовая |
| Полная сборка из исходников (`-trimpath -ldflags "-s -w"`) | **41.96 MiB** (44 003 328 Б) | −0.2% |
| **Только `postgres`** (исключены 8 остальных драйверов) | **12.44 MiB** (13 044 736 Б) | **−70.4% (в 3.4× меньше)** |

Скрипты работают через `go mod download` (кэш модулей Go + проверка контрольных сумм через `sum.golang.org`), поэтому `git` не нужен. Передаётся allowlist **нужных** драйверов, а теги исключения (`no_*`) вычисляются автоматически из полного списка `v3.30.2`: `azuresql`, `clickhouse`, `libsql`, `mssql`, `mysql`, `postgres`, `sqlite3`, `vertica`, `ydb`.

`azuresql` собирается только вместе с `mssql` (`driver_azuresql.go` требует `!no_mssql && !no_azuresql`). Если в `--drivers` / `-Drivers` указан `azuresql`, скрипты сами добавляют `mssql`, убирают дубликаты и используют итоговый список для тегов, сообщения о включённых драйверах и имени выходного файла по умолчанию.

## Требования к билд-машине

- **Go `1.26.0` или новее** в `PATH`. Минимальная версия совпадает с директивой `go` в `go.mod` у `pressly/goose v3.30.2`.
- **Доступ к сети**: `proxy.golang.org` и `sum.golang.org` (или внутренний `GOPROXY`) для `go mod download`.
- **Оболочка**: PowerShell 5.1+ / 7+ на Windows (`build-goose.ps1`) или `bash` и базовые утилиты на Linux / macOS / WSL / Git Bash / CI (`build-goose.sh`). Скрипт `build-goose.sh` использует `awk`, `basename`, `cat`, `dirname`, `mkdir`, `mktemp`, `rm`, `tr`, `uname` и `wc`, а также `go` (`go env`, `go mod download`, `go run` для разбора JSON-поля `Dir` и `go build`). В Git Bash / MSYS2 / Cygwin при наличии в `PATH` вызывается `cygpath` (преобразование путей); если `upx` — Windows-бинарник, дополнительно используется `file`, когда эта утилита доступна.
- **`upx` в `PATH`** — только при использовании флага `-Upx` / `--upx`.
- **Не требуется**: `git`, C-компилятор (`CGO_ENABLED=0`) и сама Windows: кросс-компиляция `windows/amd64` работает с Linux / macOS.

## Использование

Команды ниже можно запускать из `scripts/lite-build/` или из корня репозитория. Во втором случае укажите путь к скрипту относительно корня.

### Windows (PowerShell)

Из `scripts/lite-build/`:

```powershell
# По умолчанию: v3.30.2, только postgres, windows/amd64
.\build-goose.ps1

# Явно указать выходной файл и несколько драйверов
.\build-goose.ps1 -Version v3.30.2 -Drivers postgres,mssql -OutFile .\goose.exe

# Опционально сжать бинарник UPX (по умолчанию выключено; нужен upx в PATH)
.\build-goose.ps1 -Upx
```

Из корня репозитория:

```powershell
# По умолчанию: v3.30.2, только postgres, windows/amd64
.\scripts\lite-build\build-goose.ps1

# Явно указать выходной файл и несколько драйверов
.\scripts\lite-build\build-goose.ps1 -Version v3.30.2 -Drivers postgres,mssql -OutFile .\goose.exe

# Опционально сжать бинарник UPX (по умолчанию выключено; нужен upx в PATH)
.\scripts\lite-build\build-goose.ps1 -Upx
```

### Linux / macOS / WSL / Git Bash (кросс-компиляция в `.exe`)

Из `scripts/lite-build/`:

```bash
# Собрать windows/amd64 goose.exe только с postgres
./build-goose.sh --version v3.30.2 --drivers postgres --os windows --arch amd64 --out ./goose.exe

# Собрать linux/amd64 для CI/контейнера
./build-goose.sh --drivers postgres --os linux --arch amd64 --out ./goose

# Опционально сжать бинарник UPX (по умолчанию выключено; нужен upx в PATH)
./build-goose.sh --drivers postgres --os linux --arch amd64 --out ./goose --upx
```

Из корня репозитория:

```bash
# Собрать windows/amd64 goose.exe только с postgres
./scripts/lite-build/build-goose.sh --version v3.30.2 --drivers postgres --os windows --arch amd64 --out ./goose.exe

# Собрать linux/amd64 для CI/контейнера
./scripts/lite-build/build-goose.sh --drivers postgres --os linux --arch amd64 --out ./goose

# Опционально сжать бинарник UPX (по умолчанию выключено; нужен upx в PATH)
./scripts/lite-build/build-goose.sh --drivers postgres --os linux --arch amd64 --out ./goose --upx
```

## Проверка (21.12.2026)

- `./goose.exe` (windows/amd64, только `postgres`) — PE32+ x86-64, 12.44 MiB (13 044 736 Б).
- `./goose` (linux/amd64, только `postgres`) — 12.09 MiB (12 677 280 Б), `goose -version` → `goose version: v3.30.2`.
- `DB_OWNER=test_owner ./goose -dir ./migrations validate` — прошёл (exit 0).
- `sqlite3 :memory: status` → `sql: unknown driver "sqlite"` (лишние драйверы реально вырезаны).

## Опциональное сжатие UPX

По умолчанию UPX **выключен**. Флаги `-Upx` (PowerShell) и `--upx` (Bash) после успешного `go build` запускают `upx --best` для выходного бинарника. Для этого `upx` должен быть в `PATH`; иначе скрипт завершается с ошибкой ещё до сборки.

> **Антивирусы:** упакованные UPX `.exe` часто ловят ложные срабатывания Windows Defender / корпоративных антивирусов. Включайте `-Upx` / `--upx` только если это приемлемо для вашей среды. Без UPX теги сборки + `-s -w -trimpath` дают −70% без рисков для AV.
