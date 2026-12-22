# «Не работал, не платишь»: тексты к версии с этой функцией

Публикуются вместе со сборкой, где функция есть, и только когда сервер в режиме `on`. Для недели проверки на TestFlight
(режим `count`) политику обновить раньше: телефон уже отправляет дни.

## Политика (ntsautosiga.com/farvater/privacy-ios)

### EN, What is sent, and to whom
**Orden: days without a connection**
What: If nothing came through the VPN for two hours or more in a day while your iPhone had internet of its own, the app sends Orden your access code, the date and the times of day without a connection. It sends no sites and no addresses.
Why: To add that day to your subscription. Orden keeps the date and its decision with your code, like the payments and extensions of that code, until you delete the account. The times are not stored. For about a month Orden also remembers when your access was open, expired or paused, because only paid days are added. To check a claim, the servers keep a mark for each half hour of the last week in which your code carried traffic. The mark says nothing about what the traffic was.

### EN, On your iPhone
Days: for the last 31 days, how long the VPN was on, how long the iPhone had no internet, and when nothing came through the VPN, together with Orden's answer about each day. iOS keeps this encrypted, in the storage the app shares with its widget.

### RU, Что и кому отправляется
**Orden: дни без связи**
Что: если за день через VPN ничего не проходило два часа или дольше, а свой интернет у iPhone был, приложение отправляет Orden ваш код доступа, дату и часы без связи. Сайтов и адресов там нет.
Зачем: чтобы продлить подписку на этот день. Дату и решение по ней Orden хранит вместе с кодом, как и его оплаты с продлениями, пока вы не удалите аккаунт. Сами часы не сохраняет. Ещё Orden около месяца помнит, когда доступ был открыт, закончился или стоял на паузе: продлеваем только за оплаченные дни. Для проверки серверы неделю помнят, в какие получасы через ваш код шёл трафик. Что это был за трафик, по такой отметке узнать нельзя.

### RU, На вашем iPhone
Дни: за последний 31 день приложение помнит, сколько был включён VPN, сколько у iPhone не было интернета и когда через VPN ничего не проходило, а ещё ответ Orden по каждому дню. iOS хранит это в зашифрованном виде, в хранилище, общем с виджетом приложения.

## Заметки ревьюеру (EN)
Days (More > Days). The tunnel counts, minute by minute, whether anything came through the VPN. If nothing did for two hours or more in a day while the iPhone was awake and had internet of its own, the app reports that day to our server and the server extends the subscription by one day, up to 10 days in 30. Trial days are not extended. For App Store subscriptions the server moves the renewal date with the App Store Server API (Extend a Subscription Renewal Date), once three days have added up or after half a year. Nothing is charged and nothing is sold on this screen. To see it, sign in with the code above and open More > Days. On a new install most days read "No data", because the app starts counting when it is installed.

## Описание в App Store

### EN
If the VPN gives no connection for two hours or more in a day, that day is added to your subscription. The app counts the time itself and shows every day of the last month. Up to 10 days in 30 are added automatically; trial days are not.

### RU
Если за день связи через VPN не было два часа или дольше, подписка продлевается на сутки. Время приложение считает само и показывает каждый день за последний месяц. Автоматически возвращаем до 10 дней за 30, дни пробного периода не считаются.
