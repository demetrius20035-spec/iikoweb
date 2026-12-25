# encoding: utf-8
#
# iiko.rb — единый сборщик данных из личного кабинета партнёра iiko.
# Заменяет iikoWatir31.rb, iikoWatir32.rb, iikoWatir4.rb и iikoWatir5.rb.
#
# Запускается обработкой 1С «Оркестратор загрузки iiko», но может быть запущен и руками:
#
#   ruby iiko.rb --config C:\proj\iiko_settings.json --run-dir C:\proj\runs\test --mode invoices --from 01.11.2026 --to 30.11.2026
#   ruby iiko.rb --config ... --run-dir ... --mode cabinets   (читает cabinets_in.txt, пишет cabinets.jsonl)
#   ruby iiko.rb --config ... --run-dir ... --mode firms      (читает firms_in.txt,    пишет firms.jsonl)
#   ruby iiko.rb --config ... --run-dir ... --mode check      (проверка входа и адресов)
#
# Все адреса страниц, логин/пароль, ожидания и селекторы берутся из файла настроек (--config).
# Если какого-то ключа в файле нет — используется значение по умолчанию из DEFAULTS ниже.
#
# Ход работы скрипт пишет в <run-dir>/status_<mode>.json — по нему 1С видит прогресс и ошибки.
# Подробный журнал — <run-dir>/ruby_<mode>.log.
# Чтобы мягко остановить скрипт, достаточно создать файл <run-dir>/stop.flag.

require 'json'
require 'fileutils'
require 'watir'

Encoding.default_external = Encoding::UTF_8
Encoding.default_internal = Encoding::UTF_8

DEFAULTS = {
  'login_url'             => 'https://partners.iiko.ru/',
  'login_click_css'       => '',
  'login_user_field'      => 'username',
  'login_password_field'  => 'password',
  'username'              => 'k.sorokina@open-s.info',
  'password'              => 'z[jxecgfnm',

  'invoices_url'          => 'https://partners.iiko.ru/ru/cabinet/invoices/get-for-customers-ajax?invoiceStatus%5B0%5D=All&subdealersSelect%5B%5D=all&invoice_created_from={date_from}&invoice_created_to={date_to}&invoice_payment_from=&invoice_payment_to=&search_by=client&query=&perPage=70000',
  'cabinet_url'           => 'https://partners.iiko.ru/ru/cabinet/client-area/index.html?clientId={client_id}',
  'firms_url'             => 'https://partners.iiko.ru/ru/cabinet/client-area/index.html?clientId={client_id}',

  'browser'               => 'firefox',
  'browser_binary'        => '',
  'driver_path'           => '',
  'headless'              => false,
  'browser_restart_every' => 300,
  'browser_start_attempts' => 5,
  'browser_start_wait'    => 60,

  'login_timeout'         => 60,
  'login_pause'           => 5,
  'page_timeout'          => 300,
  'stable_seconds'        => 5,
  'cabinet_timeout'       => 30,
  'cabinet_pause'         => 1,
  'page_retries'          => 3,
  'retry_pause'           => 10,

  'invoices_tbody_css'    => 'tbody',
  'client_id_regex'       => 'client_id=([^&"\']+)',
  'invoice_id_regex'      => 'invoice_id=([^&"\']+)',
  'cabinet_tbody_css'     => 'tbody',
  'cabinet_expected_rows' => 6,
  'cabinet_name_css'      => 'li.breadcrumb-item.active',
  'cabinet_uid_css'       => 'span.copy-to-clipboard-text',
  'firms_css'             => 'div.scrolling-block.firms-list-block',
  'inn_regex'             => 'ИНН:?\s*(\d{10,12})',
  'not_found_text'        => 'Ошибка 404',
  'forbidden_text'        => 'Ошибка 403',
  'test_client_id'        => ''
}.freeze

class StopRequested < StandardError; end

# ---------------------------------------------------------------- утилиты

def parse_args(argv)
  opts = {}
  i = 0
  while i < argv.size
    if argv[i].start_with?('--')
      opts[argv[i][2..-1]] = argv[i + 1].to_s
      i += 2
    else
      i += 1
    end
  end
  opts
end

def truthy?(v)
  v == true || %w[true 1 да yes истина].include?(v.to_s.strip.downcase)
end

def now_stamp
  Time.now.strftime('%Y%m%d%H%M%S')
end

def write_atomic(path, text)
  tmp = path + '.tmp'
  File.open(tmp, 'w:UTF-8') { |f| f.write(text) }
  5.times do |n|
    begin
      File.rename(tmp, path)
      return
    rescue SystemCallError
      # файл в этот момент может читать 1С — попробуем ещё раз
      sleep(0.3 * (n + 1))
    end
  end
  File.open(path, 'w:UTF-8') { |f| f.write(text) }
end

def clean_text(s)
  s.to_s.gsub(/[\r\n\t]+/, ' ').gsub(/ {2,}/, ' ').strip
end

def read_id_list(path)
  return [] unless File.exist?(path)
  File.read(path, mode: 'r:BOM|UTF-8').split(/\r?\n/).map(&:strip).reject(&:empty?).uniq
end

# client_id, уже успешно обработанные в прошлый раз (для продолжения прерванного запуска)
def done_ids(path)
  ids = {}
  return ids unless File.exist?(path)
  File.foreach(path, mode: 'r:BOM|UTF-8') do |line|
    begin
      rec = JSON.parse(line)
      ids[rec['client_id'].to_s] = true if rec['ok']
    rescue JSON::ParserError
      next
    end
  end
  ids
end

class Status
  attr_reader :data

  def initialize(path, mode)
    @path = path
    @data = {
      'state' => 'running', 'mode' => mode, 'pid' => Process.pid,
      'started' => now_stamp, 'updated' => now_stamp,
      'total' => 0, 'processed' => 0, 'ok' => 0, 'failed' => 0, 'message' => 'Запуск'
    }
    write
  end

  def update(h = {})
    h.each { |k, v| @data[k.to_s] = v }
    @data['updated'] = now_stamp
    write
  end

  def write
    write_atomic(@path, JSON.generate(@data))
  end
end

# ---------------------------------------------------------------- основной класс

class IikoCollector
  def initialize(cfg, run_dir, mode, status, log)
    @cfg = cfg
    @run_dir = run_dir
    @mode = mode
    @st = status
    @log = log
    @browser = nil
    @pages_since_start = 0
  end

  def log(msg)
    line = "#{Time.now.strftime('%Y-%m-%d %H:%M:%S')} #{msg}"
    @log.puts(line)
    @log.flush
    puts line
  end

  def int(key)
    @cfg[key].to_i
  end

  def check_stop!
    raise StopRequested, 'Остановлено по запросу (stop.flag)' if File.exist?(File.join(@run_dir, 'stop.flag'))
  end

  # Ждёт, пока блок вернёт истину; nil — если не дождались. Ошибки внутри блока считаются «ещё нет».
  def wait_for(timeout, interval = 0.5)
    deadline = Time.now + timeout.to_f
    loop do
      begin
        r = yield
        return r if r
      rescue StandardError
        nil
      end
      return nil if Time.now > deadline
      @st.update # сердцебиение: 1С видит, что скрипт жив
      sleep interval
    end
  end

  def js(script, *args)
    @browser.execute_script(script, *args)
  end

  def save_debug(name)
    path = File.join(@run_dir, "debug_#{name}.html")
    File.open(path, 'w:UTF-8') { |f| f.write(@browser.html) }
    log("Страница сохранена для разбора: #{path}")
  rescue StandardError => e
    log("Не удалось сохранить страницу: #{e.message}")
  end

  # ---------------------------------------------- браузер и вход

  # Firefox, который при старте ставит обновление, закрывается сам («unexpectedly closed with status 0»)
  # и не запускается, пока обновление не доустановится. Поэтому ждём и пробуем снова.
  def start_browser
    attempts = [int('browser_start_attempts'), 1].max
    wait = int('browser_start_wait')
    attempt = 0
    begin
      attempt += 1
      launch_browser(truthy?(@cfg['headless']))
    rescue StopRequested
      raise
    rescue StandardError => e
      log("Браузер не запустился (попытка #{attempt} из #{attempts}): #{e.class}: #{e.message}")
      log_environment if attempt == 1
      raise if attempt >= attempts
      msg = "Браузер не запустился (возможно, обновляется), повтор через #{wait} с, попытка #{attempt + 1} из #{attempts}"
      log(msg)
      @st.update('message' => msg)
      deadline = Time.now + wait
      while Time.now < deadline
        check_stop!
        @st.update # сердцебиение
        sleep 1
      end
      retry
    end
    @pages_since_start = 0
  end

  def launch_browser(headless)
    opts = {}
    opts[:headless] = true if headless
    unless @cfg['browser_binary'].to_s.empty?
      opts[:options] = { binary: @cfg['browser_binary'] }
      opts[:options][:args] = ['--no-sandbox'] if @cfg['browser'].to_s == 'chrome'
    end
    service = {}
    service[:path] = @cfg['driver_path'] unless @cfg['driver_path'].to_s.empty?
    service[:log] = File.join(@run_dir, "driver_#{@mode}.log") # журнал geckodriver/chromedriver для разбора сбоев
    opts[:service] = service
    log("Запуск браузера #{@cfg['browser']}#{headless ? ' (без окна)' : ''}, журнал драйвера: #{service[:log]}")
    begin
      @browser = Watir::Browser.new(@cfg['browser'].to_s.to_sym, **opts)
    rescue ArgumentError => e
      raise unless e.message.include?('log')
      # старые версии selenium не умеют писать журнал драйвера — запускаем без него
      service.delete(:log)
      opts.delete(:service) if service.empty?
      @browser = Watir::Browser.new(@cfg['browser'].to_s.to_sym, **opts)
    end
  end

  def log_environment
    log("  ruby #{RUBY_VERSION}, watir #{defined?(Watir::VERSION) ? Watir::VERSION : '?'}, " \
        "selenium-webdriver #{defined?(Selenium::WebDriver::VERSION) ? Selenium::WebDriver::VERSION : '?'}")
    log("  пользователь Windows: #{ENV['USERDOMAIN']}\\#{ENV['USERNAME']}, профиль: #{ENV['USERPROFILE']}, TEMP: #{ENV['TEMP']}")
    log("  browser_binary: #{@cfg['browser_binary'].to_s.empty? ? '(авто)' : @cfg['browser_binary']}, " \
        "driver_path: #{@cfg['driver_path'].to_s.empty? ? '(авто)' : @cfg['driver_path']}")
  rescue StandardError
    nil
  end

  def close_browser
    @browser&.close
  rescue StandardError
    nil
  ensure
    @browser = nil
  end

  def login_form_present?
    @browser.input(name: @cfg['login_password_field']).present?
  rescue StandardError
    false
  end

  def login
    log("Вход: #{@cfg['login_url']}")
    @browser.goto(@cfg['login_url'])
    unless @cfg['login_click_css'].to_s.empty?
      btn = @browser.element(css: @cfg['login_click_css'])
      btn.click if wait_for(int('login_timeout')) { btn.present? }
    end
    user = @browser.input(name: @cfg['login_user_field'])
    unless wait_for(int('login_timeout')) { user.present? }
      save_debug('login')
      raise "Не найдено поле логина name=\"#{@cfg['login_user_field']}\" на #{@browser.url}. Проверьте адрес входа и настройки полей."
    end
    user.set(@cfg['username'])
    @browser.input(name: @cfg['login_password_field']).set(@cfg['password'])
    @browser.button(type: 'submit').click
    gone = wait_for(int('login_timeout')) { !login_form_present? }
    unless gone
      save_debug('login')
      raise 'Форма входа не исчезла после отправки — вход не выполнен (логин/пароль, капча или изменилась страница).'
    end
    sleep(int('login_pause'))
    log("Вход выполнен, текущий адрес: #{@browser.url}")
  end

  def start_session
    start_browser
    login
  end

  def restart_session_if_needed
    every = int('browser_restart_every')
    return unless every.positive? && @pages_since_start >= every
    log("Плановый перезапуск браузера после #{@pages_since_start} страниц")
    close_browser
    start_session
  end

  # Переход с повторами; если сессия слетела и нас выкинуло на форму входа — входим заново.
  def goto(url)
    tries = [int('page_retries'), 1].max
    tries.times do |n|
      check_stop!
      begin
        @browser.goto(url)
        @pages_since_start += 1
        if login_form_present?
          log('Сессия истекла — повторный вход')
          login
          @browser.goto(url)
        end
        return
      rescue StopRequested
        raise
      rescue StandardError => e
        log("Ошибка перехода (#{n + 1}/#{tries}) #{url}: #{e.class}: #{e.message}")
        raise if n + 1 >= tries
        sleep(int('retry_pause'))
        begin
          @browser.title
        rescue StandardError
          log('Браузер не отвечает — перезапуск')
          close_browser
          start_session
        end
      end
    end
  end

  # ---------------------------------------------- JS-помощники (одна команда вместо тысяч)

  JS_ROWS_COUNT = <<~JS.freeze
    var tb = document.querySelector(arguments[0]);
    return tb ? tb.rows.length : -1;
  JS

  JS_INVOICE_ROWS = <<~JS.freeze
    var tb = document.querySelector(arguments[0]);
    if (!tb) return null;
    var out = [];
    for (var i = 0; i < tb.rows.length; i++) {
      var tr = tb.rows[i], cells = [];
      for (var j = 0; j < tr.cells.length; j++) {
        var c = tr.cells[j];
        cells.push((c.innerText || c.textContent || '').trim());
      }
      out.push({cells: cells, html: tr.cells.length ? tr.cells[0].innerHTML : ''});
    }
    return out;
  JS

  JS_CABINET = <<~JS.freeze
    function txt(sel) {
      if (!sel) return '';
      var e = document.querySelector(sel);
      return e ? (e.innerText || e.textContent || '').trim() : '';
    }
    var tb = document.querySelector(arguments[0]);
    var rows = [];
    if (tb) {
      for (var i = 0; i < tb.rows.length; i++) {
        var tr = tb.rows[i], cells = [];
        for (var j = 0; j < tr.cells.length; j++) {
          var c = tr.cells[j];
          cells.push((c.innerText || c.textContent || '').trim());
        }
        rows.push(cells);
      }
    }
    var firms = arguments[3] ? document.querySelector(arguments[3]) : null;
    return {
      rows: rows,
      name: txt(arguments[1]),
      uid: txt(arguments[2]),
      firms_html: firms ? firms.innerHTML : null,
      firms_text: firms ? (firms.innerText || firms.textContent || '') : null,
      body: document.body ? (document.body.innerText || '').substring(0, 20000) : ''
    };
  JS

  def rows_count(css)
    js(JS_ROWS_COUNT, css).to_i
  end

  # Ждёт, пока таблица появится и число строк перестанет меняться stable_seconds секунд.
  def wait_table_stable(css, timeout)
    stable_for = [int('stable_seconds'), 1].max
    last = -2
    since = Time.now
    deadline = Time.now + timeout
    loop do
      check_stop!
      n = begin
        rows_count(css)
      rescue StandardError
        -1
      end
      if n != last
        last = n
        since = Time.now
      elsif n >= 0 && Time.now - since >= stable_for
        return n
      end
      return nil if Time.now > deadline
      @st.update(message: "Ожидание загрузки таблицы, строк: #{[n, 0].max}")
      sleep 1
    end
  end

  def body_text
    js('return document.body ? (document.body.innerText || "").substring(0, 20000) : "";').to_s
  end

  def page_forbidden?(body)
    marker = @cfg['forbidden_text'].to_s
    !marker.empty? && body.to_s.include?(marker)
  end

  # Страница точно не загрузится: кабинета нет или доступ запрещён. Ждать её нет смысла.
  def page_dead?(body)
    page_not_found?(body) || page_forbidden?(body)
  end

  def page_not_found?(body)
    marker = @cfg['not_found_text'].to_s
    !marker.empty? && body.to_s.include?(marker)
  end

  # ---------------------------------------------- режимы

  def mode_invoices(date_from, date_to)
    raise 'Не заданы даты периода (--from / --to)' if date_from.to_s.empty? || date_to.to_s.empty?
    url = @cfg['invoices_url'].to_s.gsub('{date_from}', date_from).gsub('{date_to}', date_to)
    css = @cfg['invoices_tbody_css']
    start_session
    log("Список счетов: #{url}")
    @st.update(message: 'Загрузка списка счетов')
    goto(url)
    n = wait_table_stable(css, int('page_timeout'))
    if n.nil?
      save_debug('invoices')
      raise "Таблица счетов (#{css}) не появилась за #{int('page_timeout')} с. Проверьте адрес списка счетов."
    end
    log("Строк в таблице: #{n}, считываю...")
    @st.update(message: "Считывание #{n} строк")
    rows = js(JS_INVOICE_ROWS, css) || []

    cid_re = Regexp.new(@cfg['client_id_regex'])
    inv_re = Regexp.new(@cfg['invoice_id_regex'])
    out_path = File.join(@run_dir, 'invoices.jsonl')
    ok = 0
    bad = 0
    ids = {}
    File.open(out_path, 'w:UTF-8') do |f|
      rows.each do |r|
        html = r['html'].to_s
        cid = html[cid_re, 1]
        if cid.nil? || cid.empty?
          bad += 1
          log("Строка без client_id пропущена: #{r['cells'].inspect[0, 300]}") if bad <= 10
          next
        end
        ids[cid] = true
        f.puts(JSON.generate('client_id' => cid, 'invoice_id' => html[inv_re, 1].to_s,
                             'cells' => r['cells'].map { |c| clean_text(c) }))
        ok += 1
      end
    end
    File.open(File.join(@run_dir, 'clients.txt'), 'w:UTF-8') { |f| ids.each_key { |id| f.puts(id) } }
    save_debug('invoices') if ok.zero?
    msg = "Счетов: #{ok}, кабинетов: #{ids.size}, строк без client_id: #{bad}"
    log(msg)
    @st.update('total' => rows.size, 'processed' => rows.size, 'ok' => ok, 'failed' => bad, 'message' => msg)
  end

  # Общий цикл для режимов cabinets и firms: один вход — много кабинетов.
  def each_client(in_name, out_name)
    ids = read_id_list(File.join(@run_dir, in_name))
    out_path = File.join(@run_dir, out_name)
    done = done_ids(out_path)
    todo = ids.reject { |id| done[id] }
    stats = { 'total' => ids.size, 'processed' => ids.size - todo.size, 'ok' => done.size, 'failed' => 0 }
    log("Кабинетов в списке: #{ids.size}, уже обработано ранее: #{ids.size - todo.size}")
    @st.update(stats.merge('message' => "К обработке: #{todo.size}"))
    return if todo.empty?

    start_session
    File.open(out_path, 'a:UTF-8') do |f|
      todo.each do |cid|
        check_stop!
        restart_session_if_needed
        rec = begin
          yield(cid)
        rescue StopRequested
          raise
        rescue StandardError => e
          log("client_id=#{cid}: #{e.class}: #{e.message}")
          { 'client_id' => cid, 'ok' => false, 'error' => "#{e.class}: #{e.message}" }
        end
        f.puts(JSON.generate(rec))
        f.flush
        stats['processed'] += 1
        rec['ok'] ? stats['ok'] += 1 : stats['failed'] += 1
        @st.update(stats.merge('message' => "Обработано #{stats['processed']} из #{stats['total']}, ошибок #{stats['failed']}"))
      end
    end
  end

  # Открывает кабинет и ждёт, пока таблица «дорисуется». Возвращает данные страницы или запись об ошибке.
  # firms: true — страница годится, как только на ней появился блок юр. лиц, сколько бы строк ни было в таблице
  # (у кабинетов с длинным списком юр. лиц строк бывает не 6, и старый iikoWatir4 на таких ждал бесконечно).
  def open_cabinet(url_key, cid, firms: false)
    url = @cfg[url_key].to_s.gsub('{client_id}', cid)
    css = @cfg['cabinet_tbody_css']
    goto(url)
    sleep(int('cabinet_pause'))
    expected = int('cabinet_expected_rows')
    got = if firms
            wait_firms_block(int('cabinet_timeout')) || page_dead?(body_text)
          elsif expected.positive?
            wait_for(int('cabinet_timeout'), 1) { rows_count(css) == expected || page_dead?(body_text) }
          else
            wait_table_stable(css, int('cabinet_timeout'))
          end
    page = js(JS_CABINET, css, @cfg['cabinet_name_css'], @cfg['cabinet_uid_css'], @cfg['firms_css'])
    return [nil, { 'client_id' => cid, 'ok' => false, 'error' => 'not_found' }] if page_not_found?(page['body'])
    if page_forbidden?(page['body'])
      current = (@browser.url rescue url)
      save_debug("forbidden_#{cid}")
      log("client_id=#{cid}: доступ запрещён (#{@cfg['forbidden_text']}), адрес: #{current}")
      return [nil, { 'client_id' => cid, 'ok' => false,
                     'error' => "#{@cfg['forbidden_text']}: нет доступа по адресу #{current} — вход в iiko на этом адресе " \
                                'не действует, проверьте адрес в настройках' }]
    end
    unless got
      n = rows_count(css)
      current = (@browser.url rescue '?')
      log("client_id=#{cid}: не дождались таблицы (строк #{n}), адрес в браузере: #{current}")
      save_debug("timeout_#{cid}")
      hint = n.negative? ? ' (таблицы нет на странице — не та страница или нет входа)' : ''
      if firms
        flen = (js(JS_FIRMS_LEN, @cfg['firms_css']).to_i rescue -1)
        hint += flen.negative? ? " (нет блока юр. лиц #{@cfg['firms_css']})" : ' (блок юр. лиц пуст)'
      end
      return [nil, { 'client_id' => cid, 'ok' => false,
                     'error' => "timeout: строк в таблице #{n}, ожидалось #{expected > 0 ? expected : 'стабильное число'}#{hint}; адрес: #{current}" }]
    end
    [page, nil]
  end

  JS_FIRMS_LEN = <<~JS.freeze
    var e = document.querySelector(arguments[0]);
    return e ? (e.innerText || e.textContent || '').length : -1;
  JS

  # Ждёт, пока блок юр. лиц появится и его текст перестанет меняться 2 секунды (список догружается).
  def wait_firms_block(timeout)
    last = nil
    same = 0
    wait_for(timeout, 1) do
      return true if page_dead?(body_text)
      len = js(JS_FIRMS_LEN, @cfg['firms_css']).to_i
      same = len.positive? && len == last ? same + 1 : 0
      last = len
      same >= 2
    end
  end

  def mode_cabinets
    each_client('cabinets_in.txt', 'cabinets.jsonl') do |cid|
      page, err = open_cabinet('cabinet_url', cid)
      next err if err
      # Комментарий собираем как раньше (текст всех ячеек), но без многократного повтора строк.
      comment = ' ' + page['rows'].map { |cells| cells.map { |c| clean_text(c) }.join(' ') }.join('  ') + ' '
      { 'client_id' => cid, 'ok' => true, 'name' => clean_text(page['name']),
        'uid' => clean_text(page['uid']), 'comment' => comment }
    end
  end

  def mode_firms
    inn_re = Regexp.new(@cfg['inn_regex'])
    each_client('firms_in.txt', 'firms.jsonl') do |cid|
      page, err = open_cabinet('firms_url', cid, firms: true)
      next err if err
      if page['firms_html'].nil?
        save_debug("firms_#{cid}")
        next({ 'client_id' => cid, 'ok' => false, 'error' => "Не найден блок юр. лиц (#{@cfg['firms_css']})" })
      end
      source = page['firms_text'].to_s + "\n" + page['firms_html'].to_s.gsub(/<[^>]+>/, ' ')
      inns = source.scan(inn_re).flatten.uniq
      { 'client_id' => cid, 'ok' => true, 'inns' => inns, 'html' => page['firms_html'] }
    end
  end

  def mode_check(date_from, date_to)
    start_session
    msgs = ['Вход выполнен']
    unless date_from.to_s.empty?
      url = @cfg['invoices_url'].to_s.gsub('{date_from}', date_from).gsub('{date_to}', date_to)
      goto(url)
      n = wait_table_stable(@cfg['invoices_tbody_css'], int('page_timeout'))
      save_debug('check_invoices')
      msgs << (n.nil? ? 'Список счетов: таблица НЕ найдена' : "Список счетов: строк #{n}")
    end
    cid = @cfg['test_client_id'].to_s.strip
    if cid.empty?
      msgs << 'Кабинет не проверялся (не задан тестовый client_id)'
    else
      %w[cabinet_url firms_url].each do |key|
        page, err = open_cabinet(key, cid)
        save_debug("check_#{key}")
        msgs << if err
                  "#{key}: ОШИБКА #{err['error']}"
                else
                  "#{key}: «#{clean_text(page['name'])}», UID #{clean_text(page['uid'])}, блок юр. лиц #{page['firms_html'] ? 'есть' : 'нет'}"
                end
      end
    end
    msgs.each { |m| log(m) }
    @st.update('message' => msgs.join('; '))
  end

  def run(opts)
    case @mode
    when 'invoices' then mode_invoices(opts['from'], opts['to'])
    when 'cabinets' then mode_cabinets
    when 'firms'    then mode_firms
    when 'check'    then mode_check(opts['from'], opts['to'])
    else raise "Неизвестный режим: #{@mode}"
    end
  ensure
    close_browser
  end
end

# ---------------------------------------------------------------- точка входа

def main
  opts = parse_args(ARGV)
  mode = opts['mode'].to_s
  run_dir = opts['run-dir'].to_s
  abort 'Не задан --run-dir' if run_dir.empty?
  FileUtils.mkdir_p(run_dir)

  cfg = DEFAULTS.dup
  cfg_path = opts['config'].to_s
  if !cfg_path.empty? && File.exist?(cfg_path)
    user_cfg = JSON.parse(File.read(cfg_path, mode: 'r:BOM|UTF-8'))
    user_cfg.each { |k, v| cfg[k] = v unless v.nil? }
  end

  log_file = File.open(File.join(run_dir, "ruby_#{mode}.log"), 'a:UTF-8')
  status = Status.new(File.join(run_dir, "status_#{mode}.json"), mode)
  collector = IikoCollector.new(cfg, run_dir, mode, status, log_file)
  code = 0
  begin
    collector.log("=== Старт режима #{mode}, pid #{Process.pid}")
    collector.run(opts)
    status.update('state' => 'done')
    collector.log('=== Готово')
  rescue StopRequested => e
    status.update('state' => 'stopped', 'message' => e.message)
    collector.log("=== #{e.message}")
    code = 2
  rescue Exception => e # rubocop:disable Lint/RescueException
    status.update('state' => 'error', 'message' => "#{e.class}: #{e.message}")
    collector.log("=== ОШИБКА #{e.class}: #{e.message}\n#{(e.backtrace || []).first(15).join("\n")}")
    code = 1
  ensure
    log_file.close
  end
  exit(code)
end

main if $PROGRAM_NAME == __FILE__
