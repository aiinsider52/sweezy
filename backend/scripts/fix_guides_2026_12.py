#!/usr/bin/env python3
"""Correct wrong passages in 20 Swiss guides (December 2026).

Guides live in the production table `guides`. The startup seed never overwrites
existing rows, so fixing the seed JSON alone does not change live content; this
script does. It replaces exact old passages only, in `guides.content` only.

Safety:
  * dry-run by default: prints a diff and writes nothing. Writing needs --apply.
  * exact match: a passage that was edited by hand is reported and left alone.
  * idempotent: a second run finds nothing to change.
  * one transaction, and a row changed by someone else meanwhile aborts it all.
  * --apply first saves the old texts to a backup file; --restore puts them back.

Usage (from the repository root, only `sqlalchemy` and `psycopg2-binary` needed):
  export DATABASE_URL='postgresql+psycopg2://...'
  python backend/scripts/fix_guides_2026_12.py            # dry-run
  python backend/scripts/fix_guides_2026_12.py --apply    # write
  python backend/scripts/fix_guides_2026_12.py --restore fix_guides_backup_....json --apply

The same table of corrections can be applied to the bundled JSON copies:
  python backend/scripts/fix_guides_2026_12.py --json FILE [FILE ...] [--apply]

Exit codes: 0 = fine, 2 = something needs a manual look (a passage did not match
or a guide is missing), 1 = error, nothing written.
"""
from __future__ import annotations

import argparse
import difflib
import json
import os
import sys
from datetime import datetime, timezone
from pathlib import Path


# Official pages read on 2026-12-26.
SEM_FAQ = "https://www.sem.admin.ch/de/faq-ukraine"
SEM_UKRAINE = "https://www.sem.admin.ch/de/informationen-ukraine"
ZH_VICTIMS = "https://www.zh.ch/de/sicherheit-justiz/opferhilfe/opferberatung.html"
FR_VICTIMS = "https://www.fr.ch/de/alltag/bei-schwierigkeiten/opferhilfe-ohg"
CH_EMERGENCY = "https://www.ch.ch/de/sicherheit-und-recht/gefahren-und-notfalle/"
CH_LICENCE = "https://www.ch.ch/de/ausweise-und-dokumente/fuhrerausweis/fuhrerausweis-umtauschen/"
ZH_LICENCE = "https://www.zh.ch/de/mobilitaet/fuehrerausweis-fahren-lernen/auslaendischer-fuehrerausweis.html"
CH_INSURER = "https://www.ch.ch/de/gesundheit/krankenkasse/krankenkasse-abschliessen--wechseln-oder-kundigen/"
BAG_PREMIUMS = "https://www.bag.admin.ch/de/praemien-und-kosten-antworten-auf-haeufige-fragen"
BAG_PSY = "https://www.bag.admin.ch/de/neuregelung-der-psychologischen-psychotherapie-ab-1-juli-2022"
BAG_MATERNITY = "https://www.bag.admin.ch/de/krankenversicherung-leistungen-bei-mutterschaft"
BAG_VACC_PLAN = (
    "https://www.bag.admin.ch/dam/de/sd-web/Oj0BSN-w-Ggs/"
    "Schweizerischer%20Impfplan_2026_DE_Web_final.pdf"
)
BAG_VACC_DATA = "https://www.bag.admin.ch/de/rueckgabe-der-impfdaten-abgeschlossen"
ZH_SOURCE_TAX = "https://www.zh.ch/de/steuern-finanzen/steuern/quellensteuer/Quellensteuerpflichtige-Personen.html"
ESTV_3A = "https://www.estv.admin.ch/de/newnsb/6ck3kzVxBNQ4"
AHV_2027 = "https://www.ahv-iv.ch/p/1.2027.d"
AHV_PENSION = "https://www.ahv-iv.ch/p/3.01.d"
BSV_13 = "https://www.bsv.admin.ch/de/umsetzung-13-ahv-rente"


def _sources(*items: tuple[str, str]) -> str:
    lines = "\n".join(f"- [{title}]({url})" for title, url in items)
    return f"\n\n## Офіційні джерела\n\n{lines}\n- Сторінки прочитано 26 грудня 2026 року"


# guide id -> (slug, [(exact old passage, new passage), ...])
CORRECTIONS: dict[str, tuple[str, list[tuple[str, str]]]] = {
    "emergency-uk-006": ("guide-57", [
        (
            "### Негайна небезпека\n"
            "- **117** — Поліція\n"
            "- Поліція може вивести агресора з дому!\n"
            "\n"
            "### Гаряча лінія\n"
            "- **0800 44 99 99** — Frauenhaus (притулок)\n"
            "- **143** — Die Dargebotene Hand",
            "### Негайна небезпека\n"
            "- **117** — Поліція (або **112**)\n"
            "- **144** — Швидка допомога\n"
            "- Поліція може вивести агресора з дому!\n"
            "\n"
            "### Допомога постраждалим від насильства\n"
            "- **142** — національна лінія Opferhilfe: безкоштовно, конфіденційно, цілодобово\n"
            "- Вас вислухають і скерують до відповідної консультаційної служби\n"
            "- 142 — не екстрений номер. Якщо ви в небезпеці, дзвоніть **117**\n"
            "- **143** — Die Dargebotene Hand, розмова в кризі (20–70 рапенів за дзвінок)\n"
            "- **147** — Pro Juventute, для дітей і підлітків",
        ),
        (
            "- Зателефонуйте на гарячу лінію\n"
            "- Приходьте напряму (адреси конфіденційні)",
            "- Зателефонуйте **142**: вас скерують до служби, яка допоможе знайти тимчасове безпечне житло\n"
            "- Якщо небезпека зараз — **117**\n"
            "- Адреси притулків конфіденційні",
        ),
        (
            "- Männerhaus (притулок для чоловіків)\n"
            "- Консультаційні центри\n"
            "- Та сама підтримка",
            "- Männerhaus (притулок для чоловіків)\n"
            "- Консультаційні центри\n"
            "- Та сама підтримка"
            + _sources(
                ("Кантон Цюрих: Opferberatung, 142", ZH_VICTIMS),
                ("Кантон Фрібур: Opferhilfe, 142", FR_VICTIMS),
                ("ch.ch: екстрені номери", CH_EMERGENCY),
            ),
        ),
    ]),
    "emergency-uk-004": ("guide-55", [
        (
            "- **143** — Die Dargebotene Hand (будь-хто)\n"
            "- **147** — Pro Juventute (молодь)\n"
            "- **0800 182 182** — Ukrainian Lifeline",
            "- **143** — Die Dargebotene Hand (будь-хто; 20–70 рапенів за дзвінок)\n"
            "- **147** — Pro Juventute (діти й молодь)\n"
            "- **142** — Opferhilfe, для постраждалих від фізичного, психічного чи сексуального "
            "насильства (безкоштовно, конфіденційно)\n"
            "\n"
            "### Загроза життю\n"
            "- **144** — швидка допомога\n"
            "- **117** — поліція (або **112**)",
        ),
        (
            "- Caritas консультації\n- Ukrainian Lifeline\n",
            "- Caritas консультації\n",
        ),
        (
            "- Mindfulness додатки\n"
            "- Групи підтримки\n"
            "- Фізична активність\n"
            "- Соціальні контакти",
            "- Mindfulness додатки\n"
            "- Групи підтримки\n"
            "- Фізична активність\n"
            "- Соціальні контакти"
            + _sources(
                ("ch.ch: екстрені номери", CH_EMERGENCY),
                ("Кантон Цюрих: Opferberatung, 142", ZH_VICTIMS),
            ),
        ),
    ]),
    "healthcare-uk-003": ("guide-23", [
        (
            "- Психіатра (повністю, після франшизи)\n"
            "- Психотерапію за направленням психіатра",
            "- Психіатра (після франшизи ви сплачуєте 10 % витрат, дорослі — не більше 700 CHF на рік)\n"
            "- Психотерапію у психолога-психотерапевта за направленням лікаря (з 1 липня 2022 року)\n"
            "- Направити може не лише психіатр, а й педіатр чи Hausarzt із дипломом Allgemeine Innere Medizin\n"
            "- Одне направлення — до 15 сеансів, потім лікар може призначити ще до 15",
        ),
        (
            "- **147** — для молоді\n"
            "- Psychiatrische Notfall — невідкладна психіатрична",
            "- **147** — для молоді\n"
            "- **142** — для постраждалих від насильства (Opferhilfe, безкоштовно, 24/7)\n"
            "- **144** — якщо є загроза життю\n"
            "- Psychiatrische Notfall — невідкладна психіатрична",
        ),
        (
            "- Психіатр: покриває страхова\n"
            "- Психолог без направлення: 150-200 CHF/год\n"
            "- З Zusatzversicherung: частково покривається",
            "- Психіатр: покриває страхова (після франшизи та 10 % участі)\n"
            "- Психолог без направлення: платите самі, ціну запитайте наперед\n"
            "- З Zusatzversicherung: частково покривається"
            + _sources(
                ("BAG: психотерапія за направленням лікаря", BAG_PSY),
                ("BAG: франшиза та участь у витратах", BAG_PREMIUMS),
                ("ch.ch: екстрені номери", CH_EMERGENCY),
            ),
        ),
    ]),
    "healthcare-uk-005": ("guide-25", [
        (
            "- ✅ Всі огляди у гінеколога\n"
            "- ✅ УЗД (3 обов'язкові)",
            "- ✅ 7 контрольних оглядів за звичайної вагітності\n"
            "- ✅ 2 УЗД: на 12–14 та 20–23 тижні; за вагітності з ризиком — більше, якщо це потрібно",
        ),
        (
            "- Вагітність звільнена від франшизи\n"
            "- З 13 тижня до 8 тижнів після пологів",
            "- Контрольні огляди, пологи та акушерка — без франшизи й без 10 % участі\n"
            "- Інше лікування з 1 січня 2027 року — теж без доплати, від початку вагітності до 8 тижнів після пологів\n"
            "- До 31 грудня 2026 року для іншого лікування це діє лише з 13 тижня\n"
            "- Стоматологія та профілактика не звільнені від доплати",
        ),
        (
            "- 7-10 візитів за вагітність\n"
            "- УЗД: 12, 20, 32 тижні",
            "- 7 візитів за звичайної вагітності\n"
            "- УЗД: на 12–14 та 20–23 тижні",
        ),
        (
            "- 16 візитів покриває страхова",
            "- Страхова покриває до 10 візитів додому після пологів\n"
            "- До 16 візитів — після перших пологів, кесаревого розтину, передчасних пологів або народження кількох дітей",
        ),
        (
            "- Anmeldung в Gemeinde\n"
            "- Страхування дитини: протягом 3 місяців",
            "- Anmeldung в Gemeinde\n"
            "- Страхування дитини: протягом 3 місяців"
            + _sources(("BAG: вагітність, пологи та послуги акушерок", BAG_MATERNITY)),
        ),
    ]),
    "healthcare-uk-006": ("guide-26", [
        (
            "- Правець (Tetanus) — кожні 10 років\n"
            "- Дифтерія — кожні 10 років\n"
            "- Кашлюк (Pertussis)\n",
            "- Правець (Tetanus) і дифтерія — кожні 20 років у віці 25–64 років, з 65 років — кожні 10 років\n"
            "- Кашлюк (Pertussis) — одна доза у 25 років, вагітним — під час кожної вагітності\n",
        ),
        (
            "- 2 місяці: DTPa, Hib, Polio, Hep B\n"
            "- 4 місяці: повтор\n"
            "- 12 місяців: MMR\n"
            "- 12-15 місяців: Varicella (вітряна віспа)\n"
            "- Далі за планом",
            "- 2 місяці: DTPa, Hib, Polio, Hep B, пневмококи\n"
            "- 4 місяці: повтор\n"
            "- 9 місяців: MMR і Varicella (вітряна віспа), перша доза\n"
            "- 12 місяців: друга доза MMR і Varicella, повтор щеплень із 2 і 4 місяців\n"
            "- Повний перелік і подальші щеплення — у швейцарському плані щеплень (посилання внизу)",
        ),
        (
            "Принесіть свою карту до лікаря — він внесе дані в швейцарську систему.",
            "Принесіть свою карту до лікаря — він перевірить, чого бракує за швейцарським планом.",
        ),
        (
            "- Правець (якщо більше 10 років)\n"
            "- COVID-19 бустер",
            "- Правець (якщо минуло понад 20 років, а з 65 років — понад 10)\n"
            "- COVID-19 — рекомендовано з 65 років, вагітним і людям із певними хворобами",
        ),
        (
            "- bag.admin.ch — офіційні рекомендації\n"
            "- meineimpfungen.ch — електронна карта",
            "- Платформу meineimpfungen.ch закрили у травні 2021 року. Зберігайте свій Impfausweis"
            + _sources(
                ("BAG: швейцарський план щеплень 2026 (PDF, німецькою)", BAG_VACC_PLAN),
                ("BAG: закриття meineimpfungen.ch", BAG_VACC_DATA),
            ),
        ),
    ]),
    "finance-uk-001": ("guide-31", [
        (
            "### Після переходу на B/C\n"
            "- Steuererklärung (податкова декларація)\n"
            "- Заповнюєте самостійно",
            "### З дозволом B\n"
            "- Так само Quellensteuer, доки не отримаєте дозвіл C або громадянство Швейцарії\n"
            "- Виняток: ваш чоловік чи дружина має дозвіл C або швейцарське громадянство\n"
            "\n"
            "### Коли з S або B потрібна декларація\n"
            "- Обов'язково, якщо зарплата брутто — від 120 000 CHF на рік, а також за певних інших доходів чи майна\n"
            "- Добровільно, щоб врахувати витрати: заявка до 31 березня наступного року\n"
            "- Заявку не можна відкликати, і декларацію доведеться подавати щороку\n"
            "\n"
            "### З дозволом C або громадянством\n"
            "- Steuererklärung (податкова декларація)\n"
            "- Заповнюєте самостійно",
        ),
        (
            "- Внески в 3-й стовп (до 7056 CHF/рік)",
            "- Внески в 3-й стовп (за 2026 рік — до 7258 CHF, якщо у вас є пенсійна каса)",
        ),
        (
            "- Максимум: 7056 CHF/рік (2024)",
            "- Максимум, якщо є пенсійна каса: 7258 CHF у 2026 році, 7373 CHF у 2027 році\n"
            "- Максимум без пенсійної каси: 36 288 CHF у 2026 році, 36 864 CHF у 2027 році",
        ),
        (
            "> **Інсайд**: Відкрийте 3a рахунок у січні та вносіть максимум — економія 1500-3000 CHF на податках!",
            "> **Порада**: Якщо у вас Quellensteuer, внески в 3a можна врахувати лише через декларацію. "
            "Подайте заявку до 31 березня наступного року.",
        ),
        (
            "- **Abzüge** — списання\n"
            "- **Steueramt** — податкова служба",
            "- **Abzüge** — списання\n"
            "- **Steueramt** — податкова служба"
            + _sources(
                ("Кантон Цюрих: Quellensteuer, декларація та строки", ZH_SOURCE_TAX),
                ("ESTV: максимальні внески 3a на 2027 рік", ESTV_3A),
            ),
        ),
    ]),
    "doc-uk-004": ("guide-15", [
        (
            "2. Пройти тест на зір (Sehtest) — 15-20 CHF\n"
            "3. Подати документи\n"
            "4. Отримати тимчасові права",
            "2. Пройти тест на зір (Sehtest)\n"
            "3. Подати документи та оригінал посвідчення\n"
            "4. Скласти контрольну поїздку (Kontrollfahrt)\n"
            "5. Отримати швейцарські права: на випробувальний строк 3 роки або безстрокові",
        ),
        (
            "- 50-150 CHF (залежить від кантону)",
            "- Залежить від кантону; ch.ch орієнтує на суму понад 100 CHF",
        ),
        (
            "- Категорія B (легкові авто) обмінюється без іспитів",
            "- Категорія B (легкові авто): потрібна Kontrollfahrt. Україна не входить до країн, для яких її скасовано\n"
            "- Kontrollfahrt схожа на практичний іспит: треба показати, що ви знаєте правила й безпечно керуєте авто",
        ),
        (
            "- Обробка: 2-4 тижні",
            "- Строк обробки залежить від кантону",
        ),
        (
            "> **Увага**: Якщо не обміняли вчасно — потрібно здавати іспити!\n"
            "\n"
            "### Що робити\n"
            "1. Теоретичний іспит (можна українською/англійською)\n"
            "2. Практичний іспит\n"
            "3. Вартість: 500-1500 CHF загалом",
            "> **Увага**: Після 12 місяців не можна керувати авто у Швейцарії, доки ви не обміняєте права!\n"
            "\n"
            "### Що робити\n"
            "1. Подайте заявку на обмін: це можливо і після 12 місяців\n"
            "2. Врахуйте, що за прострочення можуть оштрафувати\n"
            "3. Запитайте в Strassenverkehrsamt свого кантону, що потрібно саме вам",
        ),
        (
            "> **Інсайд**: Деякі кантони приймають додаток Дія як підтвердження прав. Уточніть у Strassenverkehrsamt!",
            "> **Важливо**: Для обміну потрібен оригінал посвідчення. Якщо у вас лише цифрові права в Дії, "
            "спочатку запитайте в Strassenverkehrsamt.",
        ),
        (
            "> **Порада**: Зробіть обмін одразу після приїзду — черги бувають довгі.",
            "> **Порада**: Зробіть обмін одразу після приїзду — черги бувають довгі."
            + _sources(
                ("ch.ch: обмін іноземного посвідчення", CH_LICENCE),
                ("Кантон Цюрих: обмін і Kontrollfahrt за країнами", ZH_LICENCE),
            ),
        ),
    ]),
    "insurance-uk-004": ("guide-20", [
        (
            "### Звичайна франшиза (300 CHF)\n"
            "- Дедлайн: 30 листопада\n"
            "- Нова страхова з 1 січня\n"
            "\n"
            "### Висока франшиза (500+ CHF)\n"
            "- Дедлайн: 30 листопада\n"
            "- Або 31 березня (для зміни з 1 липня)",
            "### З 1 січня — для всіх\n"
            "- Страхова має отримати ваш лист не пізніше 30 листопада\n"
            "- Важлива дата отримання, а не поштовий штемпель\n"
            "- Франшиза та модель значення не мають\n"
            "\n"
            "### З 1 липня — лише для франшизи 300 CHF\n"
            "- Тільки якщо у вас стандартна модель (вільний вибір лікаря) і франшиза 300 CHF\n"
            "- Страхова має отримати лист не пізніше 31 березня\n"
            "- З франшизою від 500 CHF або моделлю Hausarzt, HMO чи Telmed змінити страхову можна лише з 1 січня",
        ),
        (
            "- Письмовий лист (Einschreiben)\n"
            "- До 30 листопада!\n"
            "- Або нова страхова зробить це за вас",
            "- Письмовий лист (Einschreiben), найкраще до 15 листопада\n"
            "- Має надійти до 30 листопада!\n"
            "- Старий договір розриваєте ви самі. До нової страхової подавайте заявку одразу, не чекаючи підтвердження",
        ),
        (
            "### НЕ переноситься\n"
            "- Zusatzversicherung (додаткове)\n"
            "- Потрібно оформляти окремо",
            "### Zusatzversicherung (додаткове)\n"
            "- Можна залишити в старій страховій, навіть якщо Grundversicherung ви змінюєте\n"
            "- Нова страхова може відмовити. Не розривайте старе додаткове страхування, доки не маєте згоди",
        ),
        (
            "- ❌ Змінювати під час лікування",
            "- ❌ Мати борг: якщо Mahnung прийшла до 30 листопада, а борг не сплачено до 31 грудня, змінити страхову не можна",
        ),
        (
            "> **Інсайд**: Порівнюйте щорічно — різниця може бути 100-200 CHF/місяць за те саме покриття!",
            "> **Інсайд**: Порівнюйте щорічно. Обов'язкове покриття всюди однакове, і страхова мусить прийняти вас "
            "незалежно від віку та стану здоров'я.",
        ),
        (
            "Mit freundlichen Grüssen,\n[Підпис]\n```",
            "Mit freundlichen Grüssen,\n[Підпис]\n```"
            + _sources(
                ("BAG: зміна страхової та строки", BAG_PREMIUMS),
                ("ch.ch: як змінити Krankenkasse", CH_INSURER),
            ),
        ),
    ]),
    "transport-uk-004": ("s", [
        (
            "- Шенгенська зона — 90 днів/180\n"
            "- Але є нюанси!",
            "- Дозвіл SEM на поїздку не потрібен\n"
            "- Шенгенська зона — 90 днів/180, з біометричним паспортом\n"
            "- Якщо ви за кордоном від 2 місяців, SEM припускає, що ви переїхали, і статус S може припинитися",
        ),
        (
            "- Ausweis S\n- Український паспорт\n- Страховка",
            "- Ausweis S\n- Український біометричний паспорт\n- Страховка",
        ),
        (
            "- Виїзд в Україну може вплинути на статус S\n"
            "- Коротка поїздка (до 2 тижнів) зазвичай ОК\n"
            "- Довга — ризик втрати статусу\n"
            "- Повідомте Migrationsamt!",
            "- Можна бути в Україні до 15 днів за пів року\n"
            "- Рахують за датами перетину українського кордону, туди й назад\n"
            "- Якщо довше, SEM може відкликати статус S\n"
            "- Дозвіл SEM заздалегідь не потрібен\n"
            "- Якщо отримуєте соціальну допомогу, повідомте Sozialamt своєї громади. За час поїздки її не виплачують",
        ),
        (
            "> **Інсайд**: Перед будь-якою поїздкою консультуйтесь з Migrationsamt! Правила змінюються.",
            "> **Порада**: Перед поїздкою перевірте правила в'їзду в представництві країни, куди їдете. Так радить SEM.",
        ),
        (
            "2. Повідомляйте Migrationsamt про довгі поїздки",
            "2. В Україні — не довше 15 днів за пів року",
        ),
        (
            "4. Майте страховку\n5. Не перевищуйте 90 днів",
            "4. Майте страховку\n5. У Шенгені — не довше 90 днів із 180"
            + _sources(("SEM: запитання й відповіді для людей з України", SEM_FAQ)),
        ),
    ]),
    "doc-uk-002": ("ausweis-s", [
        (
            "для громадян України, який надає широкі права.",
            "для громадян України, який надає широкі права. "
            "Федеральна рада не скасує статус S раніше 4 березня 2028 року.",
        ),
        (
            "- ✅ Право на роботу без обмежень",
            "- ✅ Право на роботу в усій Швейцарії, також самозайнятість. Про роботу треба повідомити кантон (Meldung) до її початку",
        ),
        (
            "- ❌ Не можна виїжджати з Швейцарії більше ніж на 15 днів без повідомлення",
            "- ❌ В Україні можна бути не довше 15 днів за пів року\n"
            "- ❌ Якщо ви за кордоном від 2 місяців, SEM припускає, що ви переїхали, і статус S може припинитися",
        ),
        (
            "- За 2-3 місяці до закінчення терміну\n"
            "- Migrationsamt надішле нагадування поштою",
            "- Не раніше ніж за 3 місяці й не пізніше ніж за 14 днів до закінчення терміну\n"
            "- Звертайтеся до Migrationsamt свого кантону",
        ),
        (
            "- Зазвичай безкоштовно для українців",
            "- Запитайте в Migrationsamt свого кантону",
        ),
        (
            "### Ausweis B (ВНЖ)\n"
            "- Можливий після 5 років з Ausweis S\n"
            "- Потрібно підтвердити інтеграцію (мова B1, робота)",
            "### Ausweis B, пов'язаний зі статусом S\n"
            "- Після 5 років безперервного перебування у Швейцарії\n"
            "- Окрема заява не потрібна: кантон перевіряє умови сам, коли ви продовжуєте Ausweis S\n"
            "- SEM не називає серед умов рівень мови чи роботу\n"
            "- Видають на 1 рік. Діє, доки діє статус S; правило 15 днів в Україні лишається\n"
            "\n"
            "### Ausweis B як Härtefall (не залежить від S)\n"
            "- Через 5 років можна подати окрему заяву до кантону\n"
            "- Зазвичай потрібні безстроковий трудовий договір, щонайменше рік без соціальної допомоги та мова A2 усно із сертифікатом\n"
            "- Не має бути значних боргів і серйозних правопорушень\n"
            "- Від статусу S треба відмовитися. Кантон може вимагати вищий рівень мови",
        ),
        (
            "> **Інсайд**: Якщо ви знайшли роботу — попросіть роботодавця написати рекомендаційний лист. "
            "Це допоможе при переході на B.",
            "> **Порада**: Якщо плануєте Härtefall, заздалегідь складіть мовний іспит із визнаним сертифікатом.",
        ),
        (
            "> **Увага**: Виїзд в Україну більше ніж на 15 днів може призвести до втрати статусу!",
            "> **Увага**: Якщо ви в Україні понад 15 днів за пів року, SEM може відкликати статус S!"
            + _sources(
                ("SEM: запитання й відповіді для людей з України", SEM_FAQ),
                ("SEM: рішення щодо статусу S", SEM_UKRAINE),
            ),
        ),
    ]),
    "finance-uk-005": ("guide-34", [
        (
            "- Мінімум: ~1225 CHF/місяць\n- Максимум: ~2450 CHF/місяць\n",
            "- Мінімум за повного стажу: 1260 CHF/місяць у 2026 році, 1280 CHF у 2027 році\n"
            "- Максимум за повного стажу: 2520 CHF/місяць у 2026 році, 2560 CHF у 2027 році\n"
            "- З 2026 року в грудні платять ще 13-ту пенсію за віком\n",
        ),
        (
            "- Обов'язкова при зарплаті 22050+ CHF/рік\n- Роботодавець обирає фонд\n- Внесок: 5-10% (50/50)",
            "- Обов'язкова, якщо зарплата вища за 22 680 CHF на рік (2027 рік: 23 040 CHF)\n"
            "- Роботодавець обирає фонд\n- Розмір внеску дивіться в Reglement своєї каси",
        ),
        (
            "- Можна забрати накопичення!\n- Або залишити до пенсії",
            "- Чи можна забрати накопичення, залежить зокрема від країни, куди ви їдете\n"
            "- Запитайте свою Pensionskasse до виїзду",
        ),
        (
            "- Максимум: 7056 CHF/рік",
            "- Максимум, якщо є пенсійна каса: 7258 CHF у 2026 році, 7373 CHF у 2027 році\n"
            "- Максимум без пенсійної каси: 36 288 CHF у 2026 році, 36 864 CHF у 2027 році",
        ),
        (
            "> **Інсайд**: Відкрийте 3a рахунок одразу — навіть маленькі внески дають великі податкові пільги!",
            "> **Порада**: Якщо у вас Quellensteuer, внески в 3a можна врахувати лише через декларацію. "
            "Подайте заявку до 31 березня наступного року.",
        ),
        (
            "- Жінки: 64 роки (поступово до 65)",
            "- Жінки: 64 роки й 6 місяців (1962 рік народження), 64 роки й 9 місяців (1963), 65 років (з 1964)",
        ),
        (
            "- ahv-iv.ch — розрахунок AHV\n- swisscanto.ch — калькулятор 3a",
            "- ahv-iv.ch — розрахунок AHV\n- swisscanto.ch — калькулятор 3a"
            + _sources(
                ("AHV/IV: зміни з 1 січня 2027 року", AHV_2027),
                ("AHV/IV: пенсії за віком", AHV_PENSION),
                ("BSV: 13-та пенсія AHV", BSV_13),
                ("ESTV: максимальні внески 3a на 2027 рік", ESTV_3A),
            ),
        ),
    ]),
    "emergency-uk-001": ("guide-52", [
        (
            "- **143** — Телефон довіри (Die Dargebotene Hand)\n- **147**",
            "- **142** — Opferhilfe, для постраждалих від насильства (безкоштовно, цілодобово; не екстрений номер)\n"
            "- **143** — Телефон довіри (Die Dargebotene Hand)\n- **147**",
        ),
    ]),
    "comp-uk-emergency-001": ("guide-11", [
        (
            "- **118** — пожежна\n- **143**",
            "- **118** — пожежна\n"
            "- **112** — будь-яка надзвичайна ситуація, з'єднує з поліцією\n"
            "- **142** — Opferhilfe, для постраждалих від насильства (безкоштовно, цілодобово; не екстрений номер)\n"
            "- **143**",
        ),
    ]),
    "doc-en-002": ("ausweis-s-everything-about-protection-status", [
        (
            "for Ukrainian citizens that provides extensive rights.",
            "for Ukrainian citizens that provides extensive rights. "
            "The Federal Council will not lift Status S before 4 March 2028.",
        ),
        (
            "- ✅ Right to work without restrictions",
            "- ✅ Right to work anywhere in Switzerland, also self-employed. "
            "The work must be reported to the canton before it starts",
        ),
        (
            "- ❌ Cannot leave Switzerland for more than 15 days without notification",
            "- ❌ No more than 15 days per half-year in Ukraine\n"
            "- ❌ If you stay abroad for 2 months or more, SEM assumes you have moved away and Status S may end",
        ),
        (
            "- 2-3 months before expiration\n- Migrationsamt will send a reminder by mail",
            "- No earlier than 3 months and no later than 14 days before it expires\n"
            "- Contact the Migrationsamt of your canton",
        ),
        ("- Usually free for Ukrainians", "- Ask the Migrationsamt of your canton"),
        (
            "### Ausweis B (Residence Permit)\n"
            "- Possible after 5 years with Ausweis S\n"
            "- Must demonstrate integration (B1 language, employment)",
            "### Ausweis B linked to Status S\n"
            "- After 5 years of continuous stay in Switzerland\n"
            "- No separate application: the canton checks when you renew Ausweis S\n"
            "- Issued for 1 year. Valid as long as Status S exists; the 15-day rule for Ukraine still applies\n"
            "\n"
            "### Ausweis B as a hardship case (Härtefall)\n"
            "- After 5 years you can apply to your canton\n"
            "- Usually needed: a permanent job contract, at least 1 year without social assistance "
            "and certified spoken A2\n"
            "- You must give up Status S. The canton may require a higher language level",
        ),
        (
            "> **Insider tip**: If you've found a job — ask your employer for a recommendation letter. "
            "This helps when transitioning to B.",
            "> **Tip**: If you plan a hardship application, take a recognised language test in good time.",
        ),
        (
            "> **Warning**: Leaving for Ukraine for more than 15 days may result in loss of status!",
            "> **Warning**: If you spend more than 15 days per half-year in Ukraine, SEM may revoke Status S!\n"
            f"\n## Official sources\n\n- [SEM: questions and answers on Ukraine]({SEM_FAQ})\n"
            "- Page read on 26 December 2026",
        ),
    ]),
    "doc-de-002": ("ausweis-s-alles-ber-den-schutzstatus", [
        (
            "für ukrainische Staatsangehörige mit umfassenden Rechten.",
            "für ukrainische Staatsangehörige mit umfassenden Rechten. "
            "Der Bundesrat hebt den Schutzstatus S nicht vor dem 4. März 2028 auf.",
        ),
        (
            "- ✅ Uneingeschränktes Arbeitsrecht",
            "- ✅ Arbeit in der ganzen Schweiz, auch selbständig. Sie muss dem Kanton vor Beginn gemeldet werden",
        ),
        (
            "- ❌ Ausreise über 15 Tage ohne Meldung nicht erlaubt",
            "- ❌ Höchstens 15 Tage pro Halbjahr in der Ukraine\n"
            "- ❌ Ab 2 Monaten im Ausland geht das SEM von einem Wegzug aus, der Schutzstatus S kann erlöschen",
        ),
        (
            "- 2-3 Monate vor Ablauf\n- Das Migrationsamt sendet Erinnerung per Post",
            "- Frühestens 3 Monate und spätestens 14 Tage vor Ablauf\n"
            "- Beim Migrationsamt Ihres Kantons",
        ),
        ("- Meist kostenlos für Ukrainer", "- Fragen Sie beim Migrationsamt Ihres Kantons nach"),
        (
            "### Ausweis B (Aufenthaltsbewilligung)\n"
            "- Möglich nach 5 Jahren mit Ausweis S\n"
            "- Integration nachweisen (Sprache B1, Arbeit)",
            "### Ausweis B, gekoppelt an den Schutzstatus S\n"
            "- Nach 5 Jahren ununterbrochenem Aufenthalt in der Schweiz\n"
            "- Kein separates Gesuch: Der Kanton prüft dies bei der Verlängerung des Ausweises S\n"
            "- Gültig 1 Jahr und nur, solange der Schutzstatus S besteht; die 15-Tage-Regel für die Ukraine bleibt\n"
            "\n"
            "### Ausweis B als Härtefall\n"
            "- Nach 5 Jahren ist ein Gesuch beim Kanton möglich\n"
            "- In der Regel nötig: unbefristeter Arbeitsvertrag, mindestens 1 Jahr ohne Sozialhilfe "
            "und Sprachzertifikat A2 mündlich\n"
            "- Auf den Schutzstatus S müssen Sie verzichten. Der Kanton kann ein höheres Sprachniveau verlangen",
        ),
        (
            "> **Insider-Tipp**: Wenn Sie Arbeit gefunden haben — bitten Sie den Arbeitgeber um ein "
            "Empfehlungsschreiben. Das hilft beim Übergang zu B.",
            "> **Tipp**: Planen Sie ein Härtefallgesuch, legen Sie rechtzeitig eine anerkannte Sprachprüfung ab.",
        ),
        (
            "> **Achtung**: Ausreise in die Ukraine über 15 Tage kann zum Statusverlust führen!",
            "> **Achtung**: Bei mehr als 15 Tagen pro Halbjahr in der Ukraine kann das SEM den Schutzstatus S widerrufen!\n"
            f"\n## Offizielle Quellen\n\n- [SEM: Fragen und Antworten zur Ukraine]({SEM_FAQ})\n"
            "- Seite gelesen am 26. Dezember 2026",
        ),
    ]),
    "doc-en-004": ("swiss-drivers-license", [
        (
            "2. Pass eye test (Sehtest) — 15-20 CHF\n3. Submit documents\n4. Receive temporary license",
            "2. Pass eye test (Sehtest)\n3. Submit documents and the original license\n"
            "4. Pass a control drive (Kontrollfahrt)\n"
            "5. Receive a Swiss license: on probation for 3 years or without an expiry date",
        ),
        ("- 50-150 CHF (varies by canton)", "- Varies by canton; ch.ch expects more than 100 CHF"),
        (
            "- Category B (passenger cars) exchanges without exams",
            "- Category B (passenger cars): a control drive is required. "
            "Ukraine is not among the countries that are exempt",
        ),
        ("- Processing: 2-4 weeks", "- Processing time depends on the canton"),
        (
            "> **Warning**: If not exchanged in time — you must take exams!\n"
            "\n"
            "### What to Do\n"
            "1. Theory exam (available in Ukrainian/English)\n"
            "2. Practical exam\n"
            "3. Total cost: 500-1500 CHF",
            "> **Warning**: After 12 months you may not drive in Switzerland until you have exchanged your license!\n"
            "\n"
            "### What to Do\n"
            "1. Apply for the exchange: this is still possible after 12 months\n"
            "2. Expect a possible fine for the delay\n"
            "3. Ask the Strassenverkehrsamt of your canton what you need",
        ),
        (
            "> **Insider tip**: Some cantons accept the Diia app as license confirmation. Check with Strassenverkehrsamt!",
            "> **Important**: You need the original license for the exchange. If you only have the digital one in Diia, "
            "ask the Strassenverkehrsamt first.",
        ),
        (
            "> **Advice**: Exchange right after arrival — queues can be long.",
            "> **Advice**: Exchange right after arrival — queues can be long.\n"
            f"\n## Official sources\n\n- [ch.ch: exchanging a foreign license]({CH_LICENCE})\n"
            f"- [Canton of Zurich: exchange and control drive by country]({ZH_LICENCE})\n"
            "- Pages read on 26 December 2026",
        ),
    ]),
    "doc-de-004": ("schweizer-fhrerschein", [
        (
            "2. Sehtest bestehen — 15-20 CHF\n3. Dokumente einreichen\n4. Provisorischen Führerschein erhalten",
            "2. Sehtest bestehen\n3. Dokumente und Original-Führerausweis einreichen\n"
            "4. Kontrollfahrt bestehen\n"
            "5. Schweizer Führerausweis erhalten: auf Probe für 3 Jahre oder ohne Ablaufdatum",
        ),
        ("- 50-150 CHF (je nach Kanton)", "- Je nach Kanton; ch.ch rechnet mit über 100 Franken"),
        (
            "- Kategorie B (Personenwagen) wird ohne Prüfung umgetauscht",
            "- Kategorie B (Personenwagen): Kontrollfahrt nötig. "
            "Die Ukraine gehört nicht zu den Ländern, die davon befreit sind",
        ),
        ("- Bearbeitung: 2-4 Wochen", "- Die Bearbeitungsdauer hängt vom Kanton ab"),
        (
            "> **Achtung**: Bei nicht rechtzeitigem Umtausch — Prüfungen erforderlich!\n"
            "\n"
            "### Was zu tun ist\n"
            "1. Theorieprüfung (auf Ukrainisch/Englisch möglich)\n"
            "2. Praktische Prüfung\n"
            "3. Gesamtkosten: 500-1500 CHF",
            "> **Achtung**: Nach 12 Monaten dürfen Sie in der Schweiz nicht mehr fahren, bis der Ausweis umgetauscht ist!\n"
            "\n"
            "### Was zu tun ist\n"
            "1. Umtausch beantragen: Das geht auch nach 12 Monaten noch\n"
            "2. Mit einer möglichen Busse rechnen\n"
            "3. Beim Strassenverkehrsamt Ihres Kantons fragen, was Sie brauchen",
        ),
        (
            "> **Insider-Tipp**: Einige Kantone akzeptieren die Diia-App als Führerscheinnachweis. "
            "Beim Strassenverkehrsamt nachfragen!",
            "> **Wichtig**: Für den Umtausch brauchen Sie das Original. Haben Sie nur den digitalen Ausweis in Diia, "
            "fragen Sie zuerst beim Strassenverkehrsamt.",
        ),
        (
            "> **Rat**: Tauschen Sie direkt nach Ankunft um — Warteschlangen können lang sein.",
            "> **Rat**: Tauschen Sie direkt nach Ankunft um — Warteschlangen können lang sein.\n"
            f"\n## Offizielle Quellen\n\n- [ch.ch: Umtausch des Führerausweises]({CH_LICENCE})\n"
            f"- [Kanton Zürich: Umtausch und Kontrollfahrt nach Land]({ZH_LICENCE})\n"
            "- Seiten gelesen am 26. Dezember 2026",
        ),
    ]),
    "finance-en-001": ("taxes-in-switzerland-complete-guide", [
        (
            "### After transitioning to B/C\n- Steuererklärung (tax declaration)\n- You file yourself",
            "### With permit B\n"
            "- Also Quellensteuer, unless your spouse is Swiss or has a C permit\n"
            "\n"
            "### When S or B holders need a tax return\n"
            "- Required if gross salary is CHF 120,000 or more a year, and for certain other income or assets\n"
            "- Voluntary, to claim deductions: apply by 31 March of the following year. "
            "You then have to file every year\n"
            "\n"
            "### With permit C or Swiss citizenship\n"
            "- Steuererklärung (tax declaration)\n"
            "- You file yourself",
        ),
        (
            "- 3rd pillar contributions (up to 7056 CHF/year)",
            "- 3rd pillar contributions (up to 7258 CHF for 2026 if you have a pension fund)",
        ),
        (
            "- Maximum: 7056 CHF/year (2024)",
            "- Maximum with a pension fund: 7258 CHF in 2026, 7373 CHF in 2027",
        ),
        (
            "> **Insider tip**: Open a 3a account in January and contribute the maximum — save 1500-3000 CHF on taxes!",
            "> **Tip**: If you pay Quellensteuer, 3a contributions only count if you file a tax return. "
            "Apply by 31 March of the following year.",
        ),
        (
            "- **Abzüge** — deductions\n- **Steueramt** — tax office",
            "- **Abzüge** — deductions\n- **Steueramt** — tax office\n"
            f"\n## Official sources\n\n- [Canton of Zurich: Quellensteuer and tax return]({ZH_SOURCE_TAX})\n"
            f"- [ESTV: maximum 3a contributions for 2027]({ESTV_3A})\n"
            "- Pages read on 26 December 2026",
        ),
    ]),
    "finance-de-001": ("steuern-in-der-schweiz-kompletter-guide", [
        (
            "### Nach Wechsel zu B/C\n- Steuererklärung\n- Selbst ausfüllen",
            "### Mit Ausweis B\n"
            "- Ebenfalls Quellensteuer, ausser der Ehepartner hat das Schweizer Bürgerrecht oder den Ausweis C\n"
            "\n"
            "### Wann S oder B eine Steuererklärung braucht\n"
            "- Pflicht ab 120 000 Franken Bruttolohn pro Jahr sowie bei bestimmten anderen Einkünften oder Vermögen\n"
            "- Freiwillig, um Abzüge geltend zu machen: Antrag bis 31. März des Folgejahres. "
            "Danach gilt sie jedes Jahr\n"
            "\n"
            "### Mit Ausweis C oder Schweizer Bürgerrecht\n"
            "- Steuererklärung\n"
            "- Selbst ausfüllen",
        ),
        (
            "- Säule 3a Einzahlungen (bis 7056 CHF/Jahr)",
            "- Säule 3a Einzahlungen (2026 bis 7258 CHF, wenn Sie eine Pensionskasse haben)",
        ),
        (
            "- Maximum: 7056 CHF/Jahr (2024)",
            "- Maximum mit Pensionskasse: 7258 CHF im Jahr 2026, 7373 CHF im Jahr 2027",
        ),
        (
            "> **Insider-Tipp**: Eröffnen Sie ein 3a-Konto im Januar und zahlen Sie das Maximum ein — "
            "sparen Sie 1500-3000 CHF Steuern!",
            "> **Tipp**: Zahlen Sie Quellensteuer, zählen 3a-Einzahlungen nur mit einer Steuererklärung. "
            "Beantragen Sie diese bis 31. März des Folgejahres.",
        ),
        (
            "- **Abzüge** — Abzüge\n- **Steueramt** — Steueramt",
            "- **Abzüge** — Abzüge\n- **Steueramt** — Steueramt\n"
            f"\n## Offizielle Quellen\n\n- [Kanton Zürich: Quellensteuer und Steuererklärung]({ZH_SOURCE_TAX})\n"
            f"- [ESTV: Höchstabzüge Säule 3a 2027]({ESTV_3A})\n"
            "- Seiten gelesen am 26. Dezember 2026",
        ),
    ]),
    "aaaaaaaa-bbbb-cccc-dddd-000000000103": ("guide", [
        (
            "> Важливо: страхування діє з дати реєстрації у кантоні, навіть якщо ви оформили поліс пізніше. "
            "Запізнення може призвести до доплат та штрафів.",
            "> Важливо: якщо оформити страховку протягом 3 місяців, вона діє від початку проживання, і премії платять "
            "за весь цей час. Якщо запізнитися, покриття починається лише з дати вступу, а премія може бути вищою.",
        ),
    ]),
}


def correct(content: str, pairs: list[tuple[str, str]]) -> tuple[str, list[str]]:
    """Return the corrected text and the old passages that matched neither way."""
    problems: list[str] = []
    for old, new in pairs:
        if new in content and (old in new or old not in content):
            continue  # already corrected
        if content.count(old) == 1:
            content = content.replace(old, new)
        else:
            problems.append(old)
    return content, problems


def show(label: str, before: str, after: str, problems: list[str]) -> None:
    if before == after and not problems:
        print(f"= {label}: already correct")
    elif before != after:
        print(f"~ {label}: to change")
        for line in difflib.unified_diff(before.split("\n"), after.split("\n"), "old", "new", lineterm="", n=1):
            print(f"    {line}")
    for old in problems:
        first = old.split("\n", 1)[0]
        print(f"! {label}: passage not found exactly once, check by hand: {first!r}")


def fix_json(paths: list[Path], apply: bool) -> bool:
    """Same corrections for bundled JSON lists; only the changed strings are touched."""
    clean = True
    for path in paths:
        with path.open(encoding="utf-8", newline="") as handle:
            raw = handle.read()
        updated = raw
        for item in json.loads(raw):
            entry = CORRECTIONS.get(str(item.get("id")))
            if entry is None:
                continue
            slug, pairs = entry
            before = item.get("bodyMarkdown") or item.get("content") or ""
            after, problems = correct(before, pairs)
            show(f"{path.name} {slug} ({item['id']})", before, after, problems)
            clean = clean and not problems
            if after != before:
                encoded = json.dumps(before, ensure_ascii=False)
                if updated.count(encoded) != 1:
                    raise SystemExit(f"{path}: text of {item['id']} is not unique in the file")
                updated = updated.replace(encoded, json.dumps(after, ensure_ascii=False))
        json.loads(updated)
        if apply and updated != raw:
            with path.open("w", encoding="utf-8", newline="") as handle:
                handle.write(updated)
            print(f"written: {path}")
    return clean


def open_database(url: str | None):
    from sqlalchemy import create_engine
    from sqlalchemy.engine import make_url

    if not url:
        raise SystemExit("Set DATABASE_URL or pass --database-url")
    parsed = make_url(url.replace("postgres://", "postgresql://", 1))
    if parsed.drivername == "postgresql":
        parsed = parsed.set(drivername="postgresql+psycopg2")
    print(f"database: {parsed.render_as_string(hide_password=True).split('?', 1)[0]}")
    return create_engine(parsed)


def fix_database(url: str | None, apply: bool, restore: Path | None) -> bool:
    from sqlalchemy import text

    engine = open_database(url)
    saved = json.loads(restore.read_text(encoding="utf-8")) if restore else None
    clean = True
    changes: list[dict[str, str]] = []
    with engine.begin() as connection:
        for guide_id, (slug, pairs) in CORRECTIONS.items():
            if saved is not None and guide_id not in saved:
                continue
            row = connection.execute(
                text("SELECT slug, content FROM guides WHERE id = :id"), {"id": guide_id}
            ).first()
            if row is None:
                print(f"! {slug} ({guide_id}): not in this database")
                clean = False
                continue
            before = row.content or ""
            if saved is not None:
                after, problems = saved[guide_id]["old"], []
                if before not in (after, saved[guide_id]["new"]):
                    print(f"! {slug} ({guide_id}): edited since the fix, not restored")
                    clean = False
                    continue
            else:
                after, problems = correct(before, pairs)
            show(f"{row.slug} ({guide_id})", before, after, problems)
            clean = clean and not problems
            if after != before:
                changes.append({"id": guide_id, "old": before, "new": after})

        if apply and changes:
            if saved is None:
                stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
                backup = Path(f"fix_guides_backup_{stamp}.json").resolve()
                backup.write_text(
                    json.dumps({c["id"]: c for c in changes}, ensure_ascii=False, indent=2), encoding="utf-8"
                )
                print(f"backup: {backup}")
            for change in changes:
                result = connection.execute(
                    text(
                        "UPDATE guides SET content = :new, updated_at = CURRENT_TIMESTAMP "
                        "WHERE id = :id AND content = :old"
                    ),
                    change,
                )
                if result.rowcount != 1:
                    raise SystemExit(f"{change['id']} changed meanwhile; everything rolled back, run again")
    print(f"{'updated' if apply else 'dry-run, would update'}: {len(changes)} guide(s)")
    return clean


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--apply", action="store_true", help="write the changes (default: dry-run)")
    parser.add_argument("--database-url", default=os.environ.get("DATABASE_URL"), help="default: $DATABASE_URL")
    parser.add_argument("--json", nargs="+", type=Path, metavar="FILE", help="work on JSON files, not on a database")
    parser.add_argument("--restore", type=Path, metavar="BACKUP", help="put back the texts saved by --apply")
    args = parser.parse_args()
    if args.json and args.restore:
        parser.error("--restore works on a database only")
    clean = fix_json(args.json, args.apply) if args.json else fix_database(args.database_url, args.apply, args.restore)
    if not args.apply:
        print("Nothing was written. Add --apply to write.")
    return 0 if clean else 2


if __name__ == "__main__":
    sys.exit(main())
