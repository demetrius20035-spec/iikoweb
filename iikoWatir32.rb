require 'sqlite3'
require 'watir'

db = SQLite3::Database.open 'c:\proj\client_id.db'
file = File.new("C:\\proj\\iikoWatir32.txt", "a")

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

sleep(5)

results = db.query "SELECT * FROM cid WHERE ready=0 ORDER BY id DESC"
results.each do |row|
  id = row[0]
  client_id = row[1].to_s
  ready = row[2]
  readyflag = true
  while readyflag
    begin
      browser.goto('https://partners.iiko.ru/ru/cabinet/client-area/index.html?clientId='+client_id)
	  readyflag = false
    rescue
      sleep(10)
	  readyflag = true
    end
  end

  sleep(1)

  smalltable = browser.tbody
  trc = 0
  smalltable.trs.each do |smalltr|
	trc = trc + 1
  end
  nextflag = false
  nc = 0
  while trc != 6
	sleep(1)
	smalltable = browser.tbody
	trc = 0
	smalltable.trs.each do |smalltr|
		trc = trc + 1
	end
	nc = nc + 1
	if nc > 30 then
	  nextflag = true
	  break
	end
  end
  
  if nextflag then
    next
  end

  tname = browser.li(:class => "breadcrumb-item active").text

  result = ''
  trc = 0
  smalltable.trs.each do |smalltr|
    rr = ' '
    smalltr.tds.each do |smalltd|
	  rr = rr+' '+smalltd.text
      result = result+' '+rr
    end
  end

  span = browser.span(:class => "copy-to-clipboard-text").text
  puts ''+client_id+'~'+result.gsub("\r", " ").gsub("\n", " ")+'~'+tname+'~'+span
  file.print(''+client_id+'~'+result.gsub("\r", " ").gsub("\n", " ")+'~'+tname+'~'+span)
  file.print("\r\n")
  db.execute "UPDATE cid SET ready=? WHERE id=?", [1, id]
 
end



db.close
browser.close