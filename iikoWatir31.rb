require 'sqlite3'
require 'watir'

db = SQLite3::Database.open 'c:\proj\client_id.db'

#browser = Watir::Browser.new :firefox, headless: true
browser = Watir::Browser.new :firefox

login_url = 'https://partners.iiko.ru/'
username = 'k.sorokina@open-s.info'
password = 'z[jxecgfnm'

browser.goto(login_url)

#browser.a(role: 'button').click

browser.input(:name => "username").set(username)
browser.input(:name => "password").set(password)

button = browser.button(type: "submit").click

sleep(15)

#выше логинимся, а далее собираем данные

browser.goto('https://partners.iiko.ru/ru/cabinet/invoices/get-for-customers-ajax?invoiceStatus%5B0%5D=All&subdealersSelect%5B%5D=all&invoice_created_from=01.11.2026&invoice_created_to=30.11.2026&invoice_payment_from=&invoice_payment_to=&search_by=client&query=&perPage=70000')

sleep(120)

table = browser.tbody

table.trs.each do |tr|
  r = ''
  al = 1
  addlink = ''
  tr.tds.each do |td|
	if al == 1 then
	  addlink = td.inner_html
	  al = 2
	end
	r = r+td.text+'|'
  end
  client_id = addlink[addlink.index("client_id")+10 .. addlink.index("invoice_id")-6]
  begin
	db.execute "INSERT INTO cid (id, client_id, ready) VALUES (?, ?, ?)", [nil, client_id, 0]
  rescue
	puts 'duble='+client_id
  end
end

db.close
browser.close