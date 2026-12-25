#!/usr/bin/env python3
"""Генерирует Forms/Форма/Ext/Form.xml обработки ОркестраторIIKO.

Реквизиты, команды и элементы формы описываются статически, чтобы форма была видна и
редактировалась в конфигураторе. Поля настроек берутся из функции ОписаниеНастроек()
модуля формы, поэтому после добавления настройки в модуль достаточно перезапустить:

    python3 orchestrator/epf/tools/gen_form.py
"""
import os
import re
from xml.sax.saxutils import escape

HERE = os.path.dirname(os.path.abspath(__file__))
FORM_DIR = os.path.join(HERE, '..', 'ОркестраторIIKO', 'Forms', 'Форма', 'Ext')
MODULE = os.path.join(FORM_DIR, 'Form', 'Module.bsl')
OUT = os.path.join(FORM_DIR, 'Form.xml')

NS = ('xmlns="http://v8.1c.ru/8.3/xcf/logform" xmlns:app="http://v8.1c.ru/8.2/managed-application/core" '
      'xmlns:cfg="http://v8.1c.ru/8.1/data/enterprise/current-config" '
      'xmlns:dcscor="http://v8.1c.ru/8.1/data-composition-system/core" '
      'xmlns:dcssch="http://v8.1c.ru/8.1/data-composition-system/schema" '
      'xmlns:dcsset="http://v8.1c.ru/8.1/data-composition-system/settings" '
      'xmlns:ent="http://v8.1c.ru/8.1/data/enterprise" xmlns:lf="http://v8.1c.ru/8.2/managed-application/logform" '
      'xmlns:style="http://v8.1c.ru/8.1/data/ui/style" xmlns:sys="http://v8.1c.ru/8.1/data/ui/fonts/system" '
      'xmlns:v8="http://v8.1c.ru/8.1/data/core" xmlns:v8ui="http://v8.1c.ru/8.1/data/ui" '
      'xmlns:web="http://v8.1c.ru/8.1/data/ui/colors/web" xmlns:win="http://v8.1c.ru/8.1/data/ui/colors/windows" '
      'xmlns:xr="http://v8.1c.ru/8.3/xcf/readable" xmlns:xs="http://www.w3.org/2001/XMLSchema" '
      'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" version="2.7"')

# ------------------------------------------------------------------ разбор ОписаниеНастроек()

def bsl_args(text):
    """Аргументы вызова BSL: строки "..." (с удвоенными кавычками), числа, Истина/Ложь, идентификаторы."""
    args, i, cur = [], 0, ''
    while i < len(text):
        c = text[i]
        if c == '"':
            j = i + 1
            s = ''
            while True:
                if text[j] == '"' and j + 1 < len(text) and text[j + 1] == '"':
                    s += '"'
                    j += 2
                elif text[j] == '"':
                    break
                else:
                    s += text[j]
                    j += 1
            cur = ('str', s)
            i = j + 1
            continue
        if c == ',':
            args.append(cur)
            cur = ''
        elif not c.isspace():
            cur = cur + c if isinstance(cur, str) else cur
        i += 1
    args.append(cur)
    return [a[1] if isinstance(a, tuple) else a for a in args]


def read_settings():
    src = open(MODULE, encoding='utf-8-sig').read()
    body = re.search(r'Функция ОписаниеНастроек\(\)(.*?)КонецФункции', src, re.S).group(1)
    settings, group = [], None
    for stmt in re.split(r';\s*\n', body):
        stmt = stmt.strip()
        m = re.match(r'Группа\s*=\s*"((?:[^"]|"")*)"$', stmt)
        if m:
            group = m.group(1).replace('""', '"')
            continue
        m = re.match(r'ДобавитьНастройку\((.*)\)$', stmt, re.S)
        if m:
            a = bsl_args(m.group(1))
            settings.append({'group': group, 'key': a[2], 'type': a[3], 'title': a[5]})
    if len(settings) < 40:
        raise SystemExit(f'Подозрительно мало настроек: {len(settings)}')
    return settings

# ------------------------------------------------------------------ построение XML

def title(text, tag='Title', ind=''):
    return (f'{ind}<{tag}>\n{ind}\t<v8:item>\n{ind}\t\t<v8:lang>ru</v8:lang>\n'
            f'{ind}\t\t<v8:content>{escape(text)}</v8:content>\n{ind}\t</v8:item>\n{ind}</{tag}>\n')


TYPES = {
    'Строка': '<v8:Type>xs:string</v8:Type>\n<v8:StringQualifiers>\n\t<v8:Length>0</v8:Length>\n'
              '\t<v8:AllowedLength>Variable</v8:AllowedLength>\n</v8:StringQualifiers>',
    'Дата': '<v8:Type>xs:dateTime</v8:Type>\n<v8:DateQualifiers>\n\t<v8:DateFractions>Date</v8:DateFractions>\n'
            '</v8:DateQualifiers>',
    'Булево': '<v8:Type>xs:boolean</v8:Type>',
    'Целое': '<v8:Type>xs:decimal</v8:Type>\n<v8:NumberQualifiers>\n\t<v8:Digits>10</v8:Digits>\n'
             '\t<v8:FractionDigits>0</v8:FractionDigits>\n\t<v8:AllowedSign>Any</v8:AllowedSign>\n</v8:NumberQualifiers>',
    'Число': '<v8:Type>xs:decimal</v8:Type>\n<v8:NumberQualifiers>\n\t<v8:Digits>15</v8:Digits>\n'
             '\t<v8:FractionDigits>4</v8:FractionDigits>\n\t<v8:AllowedSign>Any</v8:AllowedSign>\n</v8:NumberQualifiers>',
}


class Ids:
    def __init__(self):
        self.n = 0

    def __call__(self):
        self.n += 1
        return self.n


def indent(text, ind):
    return ''.join(ind + line + '\n' for line in text.split('\n'))


def build(settings):
    eid = Ids()

    def field(name, ind, events=None):
        x = f'{ind}<InputField name="{name}" id="{eid()}">\n{ind}\t<DataPath>{name}</DataPath>\n'
        x += f'{ind}\t<ContextMenu name="{name}КонтекстноеМеню" id="{eid()}"/>\n'
        x += f'{ind}\t<ExtendedTooltip name="{name}РасширеннаяПодсказка" id="{eid()}"/>\n'
        if events:
            x += f'{ind}\t<Events>\n'
            for ev, handler in events:
                x += f'{ind}\t\t<Event name="{ev}">{handler}</Event>\n'
            x += f'{ind}\t</Events>\n'
        return x + f'{ind}</InputField>\n'

    def checkbox(name, ind):
        return (f'{ind}<CheckBoxField name="{name}" id="{eid()}">\n{ind}\t<DataPath>{name}</DataPath>\n'
                f'{ind}\t<TitleLocation>Right</TitleLocation>\n{ind}\t<CheckBoxType>Auto</CheckBoxType>\n'
                f'{ind}\t<ContextMenu name="{name}КонтекстноеМеню" id="{eid()}"/>\n'
                f'{ind}\t<ExtendedTooltip name="{name}РасширеннаяПодсказка" id="{eid()}"/>\n'
                f'{ind}</CheckBoxField>\n')

    def button(command, ind):
        name = 'Кнопка' + command
        return (f'{ind}<Button name="{name}" id="{eid()}">\n{ind}\t<Type>UsualButton</Type>\n'
                f'{ind}\t<CommandName>Form.Command.{command}</CommandName>\n'
                f'{ind}\t<ExtendedTooltip name="{name}РасширеннаяПодсказка" id="{eid()}"/>\n{ind}</Button>\n')

    def group(name, ind, children, caption='', horizontal=False):
        x = f'{ind}<UsualGroup name="{name}" id="{eid()}">\n'
        if caption:
            x += title(caption, ind=ind + '\t')
        x += f'{ind}\t<Group>{"Horizontal" if horizontal else "Vertical"}</Group>\n'
        x += f'{ind}\t<Representation>{"WeakSeparation" if caption else "None"}</Representation>\n'
        x += f'{ind}\t<ShowTitle>{"true" if caption else "false"}</ShowTitle>\n'
        x += f'{ind}\t<ExtendedTooltip name="{name}РасширеннаяПодсказка" id="{eid()}"/>\n'
        x += f'{ind}\t<ChildItems>\n' + children(ind + '\t\t') + f'{ind}\t</ChildItems>\n'
        return x + f'{ind}</UsualGroup>\n'

    def page(name, caption, ind, children):
        x = f'{ind}<Page name="{name}" id="{eid()}">\n' + title(caption, ind=ind + '\t')
        x += f'{ind}\t<ExtendedTooltip name="{name}РасширеннаяПодсказка" id="{eid()}"/>\n'
        x += f'{ind}\t<ChildItems>\n' + children(ind + '\t\t') + f'{ind}\t</ChildItems>\n'
        return x + f'{ind}</Page>\n'

    # --- страница «Запуск»
    def run_page(ind):
        x = group('ГруппаПериод', ind, lambda i: field('ДатаС', i) + field('ДатаПо', i), horizontal=True)
        x += group('ГруппаШаги', ind, lambda i: ''.join(checkbox(n, i) for n in (
            'ЗагружатьКабинеты', 'ОбновлятьИзвестныеКабинеты', 'ЗагружатьЮЛ', 'ЮЛПоВсемКабинетам',
            'СоздаватьДокументСчетов')), caption='Что делать')
        x += group('ГруппаКнопкиЗапуска', ind, lambda i: ''.join(button(c, i) for c in (
            'Запустить', 'ПродолжитьПоследний', 'Остановить', 'ПроверитьВход', 'ОчиститьЖурнал')), horizontal=True)
        x += field('СостояниеЗапуска', ind)
        x += field('Журнал', ind)
        return x

    # --- страница «Настройки iiko»
    groups = []
    for s in settings:
        if not groups or groups[-1][0] != s['group']:
            groups.append((s['group'], []))
        groups[-1][1].append(s)

    def settings_page(ind):
        x = group('ГруппаКаталог', ind, lambda i: field('КаталогРаботы', i, [('OnChange', 'КаталогРаботыПриИзменении')]))
        x += group('ГруппаКнопкиНастроек', ind, lambda i: ''.join(button(c, i) for c in (
            'СохранитьНастройки', 'ПеречитатьНастройки', 'НастройкиПоУмолчаниюКоманда')), horizontal=True)
        for n, (caption, items) in enumerate(groups, 1):
            x += group(f'ГруппаНастроек{n}', ind, lambda i, items=items: ''.join(
                checkbox('н_' + s['key'], i) if s['type'] == 'Булево' else field('н_' + s['key'], i)
                for s in items), caption=caption)
        return x

    pages_id, pages_tip = eid(), eid()
    items = (f'\t\t<Pages name="Страницы" id="{pages_id}">\n'
             f'\t\t\t<ExtendedTooltip name="СтраницыРасширеннаяПодсказка" id="{pages_tip}"/>\n'
             f'\t\t\t<ChildItems>\n'
             + page('СтраницаЗапуск', 'Запуск', '\t\t\t\t', run_page)
             + page('СтраницаНастройки', 'Настройки iiko', '\t\t\t\t', settings_page)
             + '\t\t\t</ChildItems>\n\t\t</Pages>\n')

    # --- реквизиты
    attrs = [
        ('КаталогРаботы', 'Строка', 'Рабочий каталог на сервере 1С'),
        ('ДатаС', 'Дата', 'Счета с'),
        ('ДатаПо', 'Дата', 'по'),
        ('ЗагружатьКабинеты', 'Булево', 'Загрузить новые кабинеты (бывшие iikoWatir31/32 + «Заполнить справочник из маленькой таблицы»)'),
        ('ОбновлятьИзвестныеКабинеты', 'Булево', '      ↳ также перечитать уже известные кабинеты из счетов периода'),
        ('ЗагружатьЮЛ', 'Булево', 'Заполнить регистр ЮЛ (бывшие «Заполнить регистр ЮЛ2» + iikoWatir4)'),
        ('ЮЛПоВсемКабинетам', 'Булево', '      ↳ по ВСЕМ кабинетам справочника (долго, как было раньше)'),
        ('СоздаватьДокументСчетов', 'Булево', 'Создать документ «Счета IIKO» (бывшие iikoWatir5 + «Заполнить регистр счетов»)'),
        ('СостояниеЗапуска', 'Строка', 'Состояние'),
        ('Журнал', 'Строка', 'Журнал'),
    ] + [('н_' + s['key'], s['type'], s['title']) for s in settings]

    ax = ('\t\t<Attribute name="Объект" id="1">\n\t\t\t<Type>\n'
          '\t\t\t\t<v8:Type>cfg:ExternalDataProcessorObject.ОркестраторIIKO</v8:Type>\n'
          '\t\t\t</Type>\n\t\t\t<MainAttribute>true</MainAttribute>\n\t\t</Attribute>\n')
    for n, (name, typ, caption) in enumerate(attrs, 2):
        ax += f'\t\t<Attribute name="{name}" id="{n}">\n' + title(caption, ind='\t\t\t')
        ax += '\t\t\t<Type>\n' + indent(TYPES[typ], '\t\t\t\t') + '\t\t\t</Type>\n\t\t</Attribute>\n'

    # --- команды
    cmds = [
        ('Запустить', 'Запустить загрузку', 'Начать новый запуск за указанный период'),
        ('ПродолжитьПоследний', 'Продолжить последний', 'Продолжить прерванный запуск с места остановки'),
        ('Остановить', 'Остановить', 'Остановить после текущего кабинета'),
        ('ПроверитьВход', 'Проверить вход и адреса', 'Войти в iiko и открыть страницы по текущим настройкам'),
        ('ОчиститьЖурнал', 'Очистить журнал', 'Очистить журнал на форме'),
        ('СохранитьНастройки', 'Сохранить настройки', 'Записать настройки в iiko_settings.json'),
        ('ПеречитатьНастройки', 'Перечитать из файла', 'Отменить несохранённые изменения'),
        ('НастройкиПоУмолчаниюКоманда', 'Значения по умолчанию', 'Заполнить настройки значениями по умолчанию'),
    ]
    cx = ''
    for n, (name, caption, tip) in enumerate(cmds, 1):
        cx += (f'\t\t<Command name="{name}" id="{n}">\n' + title(caption, ind='\t\t\t')
               + title(tip, 'ToolTip', '\t\t\t') + f'\t\t\t<Action>{name}</Action>\n\t\t</Command>\n')

    return ('<?xml version="1.0" encoding="UTF-8"?>\n'
            f'<Form {NS}>\n'
            '\t<AutoCommandBar name="ФормаКоманднаяПанель" id="-1"/>\n'
            '\t<Events>\n'
            '\t\t<Event name="OnOpen">ПриОткрытии</Event>\n'
            '\t\t<Event name="BeforeClose">ПередЗакрытием</Event>\n'
            '\t\t<Event name="OnCreateAtServer">ПриСозданииНаСервере</Event>\n'
            '\t</Events>\n'
            '\t<ChildItems>\n' + items + '\t</ChildItems>\n'
            '\t<Attributes>\n' + ax + '\t</Attributes>\n'
            '\t<Commands>\n' + cx + '\t</Commands>\n'
            '</Form>\n')


if __name__ == '__main__':
    st = read_settings()
    xml = build(st)
    with open(OUT, 'w', encoding='utf-8-sig', newline='\r\n') as f:
        f.write(xml)
    print(f'Form.xml: настроек {len(st)}, записано в {os.path.normpath(OUT)}')
