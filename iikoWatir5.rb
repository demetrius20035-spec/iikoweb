require 'watir'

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

#выше логинимся, а далее собираем данные

browser.goto('https://partners.iiko.ru/ru/cabinet/invoices/get-for-customers-ajax?invoiceStatus%5B0%5D=All&subdealersSelect%5B%5D=all&invoice_created_from=01.11.2026&invoice_created_to=30.11.2026&invoice_payment_from=&invoice_payment_to=&search_by=client&query=&perPage=70000')

sleep(30)

file = File.new("C:\\proj\\iikoWatir5.txt", "a")

table = browser.tbody

table.trs.each do |tr|
  r = ''
  al = 1
  addlink = ''
  firstpart = ''
  tr.tds.each do |td|
	if al == 1 then
	  addlink = td.inner_html
	  firstpart = td.text
	end
	if al == 2 then
	  r = r+td.text+'~'
	end
	if al == 3 then
	  r = r+td.text+'~'
	end
	if al == 6 then
	  r = r+td.text+'~'
	end
	if al == 7 then
	  r = r+td.text+'~'
	end
	if al == 8 then
	  r = r+td.text+'~'
	end
	if al == 9 then
	  r = r+td.text+'~'
	end

	#r = r+td.text+'~'
	al = al + 1
  end
  result = r
  client_id = addlink[addlink.index("client_id")+10 .. addlink.index("invoice_id")-6]
  file.print(''+firstpart+'~'+client_id+'~'+result.gsub("\r", " ").gsub("\n", " "))
  file.print("\n")
end


browser.close