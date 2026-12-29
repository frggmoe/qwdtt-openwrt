# qWDTT и MRTT для OpenWrt

[![Release](https://img.shields.io/github/v/release/frggmoe/qwdtt-openwrt)](https://github.com/frggmoe/qwdtt-openwrt/releases/latest)
[![Release date](https://img.shields.io/github/release-date/frggmoe/qwdtt-openwrt)](https://github.com/frggmoe/qwdtt-openwrt/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/frggmoe/qwdtt-openwrt/total)](https://github.com/frggmoe/qwdtt-openwrt/releases)

Проект собирает и распространяет отдельные пакеты qWDTT и MRTT для OpenWrt.
Оба клиента используют VK TURN для переноса трафика, но настраиваются
по-разному:

- **qWDTT** добавляет сетевой протокол в LuCI: **Network -> Interfaces**.
  Доступны RAW-туннель и ретрансляция WireGuard.
- **MRTT** добавляет отдельный менеджер сервисов: **Applications -> Services
  -> MRTT**. Доступны RAW-IP и WireGuard; можно держать несколько подключений,
  выбрав не более одного для маршрутизации LAN.

Пакеты, runtime-каталоги, локальные relay-адреса и firewall-зоны qWDTT и MRTT
разделены. Их можно установить одновременно.

## Поддерживаемые системы

- OpenWrt **24.10** с `opkg`.
- OpenWrt **25.12** с `apk`.
- Архитектуры, опубликованные в [feed пакетов](https://frggmoe.github.io/qwdtt-openwrt/).

Сервер qWDTT или MRTT должен быть настроен отдельно. Для настройки понадобятся
ссылка подключения или адрес сервера, пароль и уникальный ID устройства.

## Установка

### Установщик

На роутере по SSH скачайте и запустите установщик:

```sh
wget -O /tmp/qwdtt-install.sh \
  https://raw.githubusercontent.com/frggmoe/qwdtt-openwrt/main/install.sh
sh /tmp/qwdtt-install.sh
```

Установщик определяет OpenWrt, архитектуру и пакетный менеджер, предпочитает
подписанный feed и устанавливает qWDTT и MRTT. Если feed недоступен, он
скачивает пакеты из [последнего GitHub Release](https://github.com/frggmoe/qwdtt-openwrt/releases/latest)
и проверяет подпись `SHA256SUMS` ключом проекта, затем сверяет хеши пакетов.
Для этого резервного пути нужен `usign`; APK устанавливаются с
`--allow-untrusted` только после проверки подписи manifest. Русские переводы
устанавливаются по умолчанию. Чтобы пропустить их:

```sh
sh /tmp/qwdtt-install.sh -en
```

Установщик не создает туннели и не задает учетные данные. После установки
настройте нужный сервис в LuCI.

### Вручную

Сначала добавьте доверенный ключ и feed для своей архитектуры по инструкции
[docs/custom-feed.md](docs/custom-feed.md), затем установите пакеты.

Для qWDTT:

```sh
opkg install qwdtt-client luci-proto-qwdtt luci-i18n-qwdtt-ru
# OpenWrt 24.10

apk add qwdtt-client luci-proto-qwdtt luci-i18n-qwdtt-ru
# OpenWrt 25.12
```

Для MRTT:

```sh
opkg install mrtt-client luci-app-mrtt luci-i18n-mrtt-ru
# OpenWrt 24.10

apk add mrtt-client luci-app-mrtt luci-i18n-mrtt-ru
# OpenWrt 25.12
```

Зависимости клиентов включают WireGuard, `kmod-tun` и необходимые сетевые
утилиты. Переводы LuCI поставляются отдельными пакетами.

## qWDTT

### Создание туннеля

1. Откройте **Network -> Interfaces -> Add new interface** и выберите протокол
   **qWDTT**.
2. На вкладке qWDTT выберите режим и задайте адрес сервера, пароль и уникальный
   `Device ID`. Можно импортировать ссылку `qwdtt://` или `wdtt://`.
3. Выберите способ доступа к VK:
   - **VK Teams** — вариант по умолчанию; клиент подключается как гость,
     хеши ссылок на звонки не требуются.
   - **VK call links** — укажите хеш звонка или вставьте ссылку на звонок VK.
     Несколько хешей и cookie сессии VK доступны для этого режима.
4. Сохраните настройки и нажмите **Save & Apply**.

Для каждого туннеля нужен отдельный `Device ID`. Локальный UDP-порт также
должен быть уникальным среди qWDTT WireGuard-relay туннелей. Учитывайте
ограничения числа воркеров, показанные рядом с полем **Workers**.

### RAW

В режиме RAW qWDTT создает TUN-интерфейс, получает его IPv4-адрес от сервера
и передает через него трафик. LuCI выбирает отдельную таблицу маршрутизации.
Опция **Route LAN client traffic through this tunnel** включена при создании
и добавляет правило для трафика, пришедшего из LAN. Если нужно направлять
только часть устройств или назначений, измените правило в
**Network -> Routing**.

Пример минимальной настройки через UCI:

```sh
uci set network.qwdtt0=interface
uci set network.qwdtt0.proto='qwdtt'
uci set network.qwdtt0.mode='rawtun'
uci set network.qwdtt0.peer_host='SERVER_HOST'
uci set network.qwdtt0.peer_port='56003'
uci set network.qwdtt0.ip4table='51820'
uci set network.qwdtt0.device_id='router-unique-id'
uci set network.qwdtt0.password='CONNECTION_PASSWORD'

# Чтобы направить LAN через туннель:
uci set network.qwdtt0_rule=rule
uci set network.qwdtt0_rule.in='lan'
uci set network.qwdtt0_rule.lookup='51820'
uci set network.qwdtt0_rule.priority='9999'

uci commit network
ifup qwdtt0
```

Перед использованием проверьте, что `ip4table` и priority правила не заняты
другими интерфейсами. Не назначайте туннелю основную таблицу маршрутизации:
клиенту нужен обычный WAN-маршрут для связи с сервером.

### WireGuard relay

В режиме WireGuard интерфейс qWDTT сам не переносит IP-трафик. Он передает
локальный UDP-порт через VK TURN на WireGuard listener сервера. Порт сервера
по умолчанию — `56000`, локальный relay слушает `127.0.0.1:9000`.

Для передачи трафика нужен отдельный обычный интерфейс **WireGuard** в LuCI:

1. Создайте qWDTT-интерфейс в режиме **WireGuard** и дождитесь появления
   `/var/run/qwdtt/<имя-интерфейса>.wg`.
2. Создайте WireGuard-интерфейс и перенесите из файла приватный ключ, адрес,
   публичный ключ peer и `AllowedIPs`.
3. В настройках peer укажите endpoint `127.0.0.1` и локальный relay-порт
   qWDTT. Включите **Route Allowed IPs** и задайте WireGuard отдельную таблицу
   маршрутизации.
4. Если нужно направлять LAN через carrier, создайте policy rule для этой
   таблицы и правило SNAT с IPv4-адресом из WireGuard-конфигурации.

Таким образом, qWDTT-интерфейс является транспортным relay, а ключи,
маршрутизация и WireGuard carrier принадлежат отдельному `proto wireguard`
интерфейсу. LAN через такой carrier направляется только при наличии отдельного
правила маршрутизации. Файл `.wg` содержит приватный ключ — не публикуйте его
и не передавайте посторонним.

Пример создания carrier через UCI (значения в верхнем регистре возьмите из
`.wg`; имя peer и carrier должно соответствовать имени вашего сервиса):

```sh
uci set network.qwdtt0_wg=interface
uci set network.qwdtt0_wg.proto='wireguard'
uci set network.qwdtt0_wg.private_key='WG_PRIVATE_KEY'
uci add_list network.qwdtt0_wg.addresses='WG_ADDRESS'
uci set network.qwdtt0_wg.mtu='1280'
uci set network.qwdtt0_wg.ip4table='51821'

uci set network.qwdtt0_wg_peer=wireguard_qwdtt0_wg
uci set network.qwdtt0_wg_peer.public_key='WG_PEER_PUBLIC_KEY'
uci set network.qwdtt0_wg_peer.endpoint_host='127.0.0.1'
uci set network.qwdtt0_wg_peer.endpoint_port='9000'
uci set network.qwdtt0_wg_peer.persistent_keepalive='25'
uci add_list network.qwdtt0_wg_peer.allowed_ips='0.0.0.0/0'
# Добавьте отдельный add_list для каждого оставшегося AllowedIPs из .wg.
uci set network.qwdtt0_wg_peer.route_allowed_ips='1'

# Необязательно: отправлять весь трафик LAN через таблицу carrier.
uci set network.qwdtt0_wg_rule=rule
uci set network.qwdtt0_wg_rule.in='lan'
uci set network.qwdtt0_wg_rule.lookup='51821'
uci set network.qwdtt0_wg_rule.priority='9999'

uci commit network
ifup qwdtt0_wg
```

Если WAN/сеть сервера используют другие таблицы или priorities, выберите
свободные значения вместо `51821` и `9999`. Для доступа из LAN может
потребоваться SNAT: создайте firewall NAT rule с source zone `qwdtt`, output
device `qwdtt0_wg`, target `SNAT` и `snat_ip`, равным IPv4-адресу carrier из
файла `.wg`.

### Статус и диагностика qWDTT

Состояние qWDTT-интерфейсов доступно в **Status -> qWDTT**. LuCI показывает
сервер, ID устройства, активные сессии, адрес и счетчики трафика. Ошибки
подключения также отображаются в **Network -> Interfaces**.

Для диагностики по SSH:

```sh
logread -e qwdtt0
ip rule show
ip route show table 51820
```

## MRTT

MRTT настраивается отдельно от qWDTT: откройте
**Applications -> Services -> MRTT**.

### Добавление сервиса

1. Нажмите **Add service**.
2. Выберите **WireGuard relay** или **Raw-IP tunnel**.
3. Вставьте ссылку `mrtt://` и нажмите **Import link**.
4. Сохраните сервис; уникальный ID создается автоматически.

Ссылка определяет привязанный на сервере аккаунт; добавлять аккаунты в LuCI
или хранить на роутере учетные данные аккаунта не нужно. При разрешенном
сервером автоматическом выборе используется VK Teams.

### Raw-IP

RAW-IP подключается к отдельному UDP listener сервера, включаемому параметром
`-listen-raw`. Укажите в поле **Server UDP port** именно его порт: порт из
ссылки может относиться к другому listener. Если сервер RAW listener не
запустил, клиент не подключится.

Сервер назначает TUN-адрес, а LuCI использует отдельную таблицу маршрутизации.
При включенном **Route LAN through this tunnel** LuCI создает уникальные
`ip4table` и правило для LAN. Конфигурация RAW не создает WireGuard-интерфейс.

### WireGuard relay

В режиме WireGuard MRTT создает отдельный carrier, таблицу маршрутизации и
SNAT после получения конфигурации от сервера. Локальный relay MRTT слушает
`127.0.0.2`, отдельно от qWDTT на `127.0.0.1`.

### Маршрутизация LAN через MRTT

Флажок **Route LAN through this tunnel** выбирает сервис для трафика,
пришедшего от LAN-клиентов. Это маршрут **из LAN через туннель**, а не
публикация LAN для удаленного сервера. В WireGuard режиме назначения зависят
от `AllowedIPs`; в RAW-IP режиме используется default route отдельной таблицы.
Обмен между устройствами домашней LAN остается локальным.

Для LAN одновременно выбирается не более одного MRTT-сервиса. Если включить
этот флажок у другого сервиса, предыдущий перестанет быть LAN-маршрутом.
Остальные туннели могут оставаться подключенными, но не будут перехватывать
общий трафик LAN. Если снять флажок у всех сервисов, LAN не направляется через
MRTT.

## Совместная работа qWDTT и MRTT

Это независимые пакеты и сетевые протоколы:

| Компонент | qWDTT | MRTT |
| --- | --- | --- |
| Протокол netifd | `qwdtt` | `mrtt` |
| Настройка в LuCI | Network -> Interfaces | Applications -> Services -> MRTT |
| Клиент | `qwdtt-client` | `mrtt-client` |
| Runtime | `/var/run/qwdtt` | `/var/run/mrtt` |
| Профили | `/etc/qwdtt` | `/etc/mrtt` |
| Локальный relay | `127.0.0.1` | `127.0.0.2` |
| Firewall zone | `qwdtt` | `mrtt` |

Не используйте одинаковый `Device ID` для активных qWDTT- и MRTT-туннелей:
серверы могут идентифицировать ими устройство. При этом локальные relay-порты
могут совпадать между двумя протоколами — адреса прослушивания разные.

## Обновление и удаление

Обновите пакеты через **System -> Software** или повторно запустите установщик.
Вручную:

```sh
opkg update
opkg upgrade qwdtt-client luci-proto-qwdtt luci-i18n-qwdtt-ru \
  mrtt-client luci-app-mrtt luci-i18n-mrtt-ru
```

```sh
apk update
apk upgrade qwdtt-client luci-proto-qwdtt luci-i18n-qwdtt-ru \
  mrtt-client luci-app-mrtt luci-i18n-mrtt-ru
```

Конфигурация сетевых интерфейсов хранится в `/etc/config/network` и
сохраняется при обновлении. При удалении пакетов интерфейсы qWDTT/MRTT в UCI
остаются; пакет MRTT удаляет созданные им carrier-интерфейсы и firewall zone.
Перед удалением qWDTT проверьте и удалите его вручную созданный WireGuard
carrier, если он больше не нужен.

Удаление:

```sh
opkg remove luci-i18n-mrtt-ru luci-app-mrtt mrtt-client \
  luci-i18n-qwdtt-ru luci-proto-qwdtt qwdtt-client
```

```sh
apk del luci-i18n-mrtt-ru luci-app-mrtt mrtt-client \
  luci-i18n-qwdtt-ru luci-proto-qwdtt qwdtt-client
```

## Сборка и тесты

Go-клиент находится в `client/`. На Linux запустите из корня репозитория:

```sh
(cd client && go test ./... && go vet ./...)
```

Shell-тесты сетевого протокола, RAW/WireGuard режимов и release-подписи:

```sh
sh mrtt-client/tests/proto.sh
sh mrtt-client/tests/wg-setup.sh
sh tests/install-release.sh
sh qwdtt-client/tests/proto.sh
```

Для сборки пакетов требуется Docker, Go и `jq`:

```sh
./build.sh ipk   # OpenWrt 24.10
./build.sh apk   # OpenWrt 25.12
./build.sh all   # обе ветки
```

Результат сборки находится в `dist/`. Подробности о форматах, архитектурах и
подписях feed описаны в [docs/custom-feed.md](docs/custom-feed.md).

## Лицензия

GNU General Public License v3.0 или новее. См. [LICENSE](LICENSE).
