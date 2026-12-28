# qWDTT for OpenWrt

[![Release](https://img.shields.io/github/v/release/code2fingers/qwdtt-openwrt)](https://github.com/code2fingers/qwdtt-openwrt/releases/latest)
[![Release date](https://img.shields.io/github/release-date/code2fingers/qwdtt-openwrt)](https://github.com/code2fingers/qwdtt-openwrt/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/code2fingers/qwdtt-openwrt/total)](https://github.com/code2fingers/qwdtt-openwrt/releases)

qWDTT-клиент для роутеров OpenWrt с возможностью настройки через
UCI и веб-интерфейс LuCI, а также с отдельной страницей LuCI для
отслеживания состояния туннелей qWDTT.
Клиент поддерживает два режима работы - **RAW** и **WireGuard**.
Репозиторий также содержит отдельные пакеты MRTT для управления несколькими
серверно-привязанными WireGuard-туннелями через **Applications -> Services**.

Репозиторий также содержит обновляемый
[feed пакетов OpenWrt](https://code2fingers.github.io/qwdtt-openwrt/)
для удобной установки и обновления.

[SpaceNeuroX/qwdtt-openwrt](https://github.com/SpaceNeuroX/qwdtt-openwrt) -
исходный проект клиента qWDTT для OpenWrt, на основе которого создан этот
проект.

## Интерфейс LuCI

<table>
<tr>
<td align="center" valign="top"><b>Страница статуса и проверки интерфейсов qWDTT</b><br>
<a href="https://github.com/user-attachments/assets/b3a04c96-cdb1-4baa-9bce-a3b16e31e505"><img width="240" alt="Страница статуса qWDTT" src="https://github.com/user-attachments/assets/b3a04c96-cdb1-4baa-9bce-a3b16e31e505" /></a></td>
<td align="center" valign="top"><b>Добавление интерфейса qWDTT</b><br>
<a href="https://github.com/user-attachments/assets/1442beef-f532-46bf-8cd0-1b1cd3847a23"><img width="240" alt="Добавление интерфейса qWDTT" src="https://github.com/user-attachments/assets/1442beef-f532-46bf-8cd0-1b1cd3847a23" /></a></td>
<td align="center" valign="top"><b>Настройка интерфейса qWDTT</b><br>
<a href="https://github.com/user-attachments/assets/3fc62867-46c5-46c9-bc76-e1f07e039664"><img width="240" alt="Настройка интерфейса qWDTT" src="https://github.com/user-attachments/assets/3fc62867-46c5-46c9-bc76-e1f07e039664" /></a></td>
</tr>
</table>

## Требования

- Роутер с OpenWrt 24.10 или 25.12.
- Свободное место на флеш-памяти: 7-9 МБ в зависимости от типа памяти
  роутера, на x86 - около 15 МБ.
- Настроенный сервер qWDTT с включенным слушателем нужного режима: **RAW**
  (обычно UDP-порт 56003) или основным для **WireGuard** (обычно 56000).
- Данные подключения: адрес сервера и пароль. Хеш звонка VK нужен только
  для доступа через ссылки на звонки VK.

## Быстрый старт

Выполнить на роутере по SSH:

```sh
sh <(wget -O - https://raw.githubusercontent.com/code2fingers/qwdtt-openwrt/main/install.sh)
```

Альтернативный вариант без установки пакета с русским переводом `luci-i18n-qwdtt-ru`:

```sh
sh <(wget -O - https://raw.githubusercontent.com/code2fingers/qwdtt-openwrt/main/install.sh) -en
```

Скрипт определяет менеджер пакетов, добавляет feed и его ключ, устанавливает
пакеты qWDTT и MRTT, а также пакет с русским переводом
`luci-i18n-qwdtt-ru` и `luci-i18n-mrtt-ru`.

Дальше - раздел [Настройка](#настройка).

## Возможности

- Два режима: **RAW** - интерфейс сам является туннелем и получает адрес от
  сервера; **WireGuard** - интерфейс только ретранслирует локальный UDP-порт
  до WireGuard на сервере.
- Поддержка нескольких туннелей одновременно, в том числе к разным серверам.
- Настройка qWDTT через LuCI на странице Network -> Interfaces.
- Отдельный MRTT WireGuard-клиент и менеджер сервисов, изолированные от qWDTT.
- Страница состояния с возможностью проверки туннелей.

## Установка и обновление

Пакеты раздаются через подписанный
[feed](https://code2fingers.github.io/qwdtt-openwrt/): роутер проверяет
подпись индекса при обновлении списков пакетов. Подробно о feed, архитектурах
и ключах - [docs/custom-feed.md](docs/custom-feed.md). Сами пакеты лежат
также на странице [Releases](../../releases/latest).

Способы установки:

1. **Одной командой** по SSH - см. [Быстрый старт](#быстрый-старт).
2. **Вручную через менеджер пакетов**: добавить feed и его ключ, затем
   `opkg install` или `apk add` - см. [docs/custom-feed.md](docs/custom-feed.md).
3. **Через LuCI, без SSH**:
   1. В System -> Administration -> Repo Public Keys вставить адрес ключа и
      нажать Add key:
      - 25.12: `https://code2fingers.github.io/qwdtt-openwrt/qwdtt.pem`
      - 24.10: `https://code2fingers.github.io/qwdtt-openwrt/fa06b754936d35c5`
   2. В System -> Software -> Configuration добавить строку feed для своей
      архитектуры (адреса - на [странице feed](https://code2fingers.github.io/qwdtt-openwrt/))
      и нажать Update lists.
   3. Установить `qwdtt-client`, `luci-proto-qwdtt`, `luci-i18n-qwdtt-ru`,
      `mrtt-client`, `luci-app-mrtt` и `luci-i18n-mrtt-ru`.

**Обновление.** Новые версии приходят через тот же feed: кнопкой Upgrade в
System -> Software, повторным запуском `install.sh` или командой

```sh
opkg update && opkg upgrade qwdtt-client luci-proto-qwdtt luci-i18n-qwdtt-ru mrtt-client luci-app-mrtt luci-i18n-mrtt-ru   # 24.10
apk update && apk upgrade qwdtt-client luci-proto-qwdtt luci-i18n-qwdtt-ru mrtt-client luci-app-mrtt luci-i18n-mrtt-ru     # 25.12
```

Настройки туннелей хранятся в стандартном файле `/etc/config/network` и при обновлении
сохраняются. Туннели после обновления перезапускаются автоматически.

**Удаление.**

```sh
opkg remove luci-i18n-mrtt-ru luci-app-mrtt mrtt-client luci-i18n-qwdtt-ru luci-proto-qwdtt qwdtt-client   # 24.10
apk del luci-i18n-mrtt-ru luci-app-mrtt mrtt-client luci-i18n-qwdtt-ru luci-proto-qwdtt qwdtt-client       # 25.12
```

Интерфейсы туннелей в `/etc/config/network` при этом остаются. Если туннель работал
в режиме WireGuard, перед удалением удалить интерфейс `qwdtt0_wg` и его правило
`qwdtt0_wg_rule`.

## Настройка

Предполагается, что сервер qWDTT на VPS уже настроен.

Для подключения нужны несколько параметров. Их также можно взять
из ссылки `wdtt://` или `qwdtt://`:

| Параметр | В ссылке `wdtt://` | В ссылке `qwdtt://` |
| --- | --- | --- |
| Адрес сервера | `add` | хост в `peer` |
| Порт сервера | `dtls` (для WireGuard) | порт в `peer` |
| Пароль | `id` | `pass` |
| Хеш звонка VK | - | `hashes` |
| Идентификатор устройства | `did`, если есть | - |
| Локальный порт (WireGuard) | `lp` | `port` |

Доступ к VK по умолчанию - через VK Teams: клиент сам создает звонки как
гость, хеш не нужен. Для доступа через ссылки на звонки VK туннелю нужны
`vk_auth` и хотя бы один хеш:

```sh
uci set network.qwdtt0.vk_auth='anonymous'
uci add_list network.qwdtt0.hash='ХЕШ_ЗВОНКА'
```

qWDTT настраивается в **Network -> Interfaces**. Режим RAW также доступен
для новых qWDTT-интерфейсов через UCI.

<details>
<summary><b>RAW</b></summary>

**Через UCI**

```sh
uci set network.qwdtt0=interface
uci set network.qwdtt0.proto='qwdtt'
uci set network.qwdtt0.ip4table='51820'
uci set network.qwdtt0.peer_host='IP_АДРЕС_СЕРВЕРА'
uci set network.qwdtt0.device_id='ИДЕНТИФИКАТОР_УСТРОЙСТВА'
uci set network.qwdtt0.password='ПАРОЛЬ'

uci set network.qwdtt0_rule=rule
uci set network.qwdtt0_rule.in='lan'
uci set network.qwdtt0_rule.lookup='51820'
uci set network.qwdtt0_rule.priority='9999'

uci commit network
ifup qwdtt0
```

Своя таблица (`ip4table`) обязательна: маршрут по умолчанию через туннель в
основной таблице увел бы в него и трафик самого клиента к VK.

</details>

<details>
<summary><b>WireGuard для qWDTT</b></summary>

В этом режиме интерфейс qWDTT ретранслирует локальный UDP-порт до WireGuard
на сервере. Маршруты, NAT и сам интерфейс WireGuard настраиваются автоматически.

Добавьте интерфейс с протоколом qWDTT в **Network -> Interfaces** и выберите
WireGuard-режим. Этот режим ретранслирует UDP до серверного WireGuard;
маршрутизация настраивается отдельным интерфейсом `proto wireguard`.

</details>

## MRTT: сервисы WireGuard

MRTT устанавливается отдельными пакетами `mrtt-client` и `luci-app-mrtt`.
Установщик одной командой ставит их вместе с qWDTT. Вручную:

```sh
opkg install mrtt-client luci-app-mrtt luci-i18n-mrtt-ru   # OpenWrt 24.10
apk add mrtt-client luci-app-mrtt luci-i18n-mrtt-ru        # OpenWrt 25.12+
```

1. Откройте **Applications -> Services -> MRTT** и выберите **Add service**.
2. Вставьте ссылку `mrtt://` и нажмите **Import link**. Сервер определяет,
   какой аккаунт привязан к ссылке; добавлять аккаунты в панель не нужно.
   При разрешённом сервером автоматическом выборе используется VK Teams.
3. Укажите уникальный ID устройства, локальный порт и число потоков, затем
   нажмите **Save and apply**. Можно создать несколько MRTT-туннелей.

MRTT поддерживает только WireGuard. Для каждого сервиса создаётся отдельный
WireGuard carrier (`<service>_wg`), таблица маршрутизации и SNAT. Опция
**Route LAN through this tunnel** выбирает, через какой туннель направлять
трафик, пришедший от LAN-клиентов. Это маршрут **из LAN через туннель**, а не
маршрут из туннеля в домашнюю сеть и не публикация LAN для удалённого сервера.
Обычно через выбранный туннель пойдёт интернет-трафик клиентов; точные
назначения определяются маршрутами `AllowedIPs` из конфигурации WireGuard.
Обычный обмен между устройствами домашней LAN остаётся локальным.

Одновременно для LAN может быть выбран только один MRTT-сервис: при выборе
другого предыдущий перестаёт маршрутизировать LAN. Остальные MRTT-туннели
могут оставаться подключёнными, но не получают правило для общего трафика
LAN. Если снять выбор со всех сервисов, LAN не будет направляться через MRTT.
Клиент, netifd-протокол, runtime-файлы (`/var/run/mrtt`), профили
(`/etc/mrtt`) и firewall-зона `mrtt` изолированы от qWDTT, поэтому оба
набора пакетов могут оставаться установленными одновременно. Локальный relay
слушает `127.0.0.2`, отдельно от qWDTT на `127.0.0.1`.

Сервер MRTT должен поддерживать получение привязки по HTTPS и выдавать
WireGuard-конфигурацию устройству. Ошибки соединения и TLS не переключаются
автоматически на VK Teams.

## Проверка

- **Страница состояния** - Status -> qWDTT: сервер,
  идентификатор устройства, сколько сессий работает, адрес и счетчики.
  Блок «Проверка туннеля» пингует адрес через сам туннель, а туннель в режиме
  WireGuard - через его интерфейс WireGuard.
- **Ошибки** - если туннель не поднимается, причина отображается на странице
  интерфейса. Исправьте параметры в Applications -> Services -> qWDTT и
  примените изменения; если после этого туннель не переподключился, нажмите
  Restart на его интерфейсе.
- **Логи** - в System -> System Log или по SSH. Рабочее подключение в режиме
  RAW пишет `RAW config received`, затем `TUN attached, traffic is flowing`.

```sh
logread -e qwdtt0
ip rule show
ip route show table 51820
```

## Лицензия

Этот проект распространяется под лицензией GNU General Public License v3.0.
