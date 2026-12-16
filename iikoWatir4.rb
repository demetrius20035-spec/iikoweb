require 'watir'

#browser = Watir::Browser.new :firefox, headless: true
browser2 = Watir::Browser.new :firefox

login_url = 'https://partners.iiko.ru/'
username = 'k.sorokina@open-s.info'
password = 'z[jxecgfnm'

browser2.goto(login_url)

# link2 = browser2.a(role: 'button')
# link2.click

browser2.input(:name => "username").set(username)
browser2.input(:name => "password").set(password)

button2 = browser2.button(type: "submit")
button2.click


  
  browser2.goto('https://pp.iiko.ru/ru/cabinet/client-area/index.html?clientId='+ARGV[0])

  sleep(1)

  #puts browser.tbody.text.strip
  
  cont = browser2.main.inner_html
  #puts cont
  if cont.include? "Ошибка 404"
    puts "String includes 'Error 404'"
	browser2.close
	exit
  end

  smalltable = browser2.tbody
  trc = 0
  smalltable.trs.each do |smalltr|
	trc = trc + 1
  end
  #puts trc
  while trc != 6
	sleep(1)
	smalltable = browser2.tbody
	trc = 0
	smalltable.trs.each do |smalltr|
		trc = trc + 1
	end
    #puts trc
  end
  #puts "*****"

  inntable = browser2.div(:class => "scrolling-block firms-list-block").inner_html
  puts inntable
  
  file = File.new("C:\\proj\\iikoWatir4.txt", "a")
  file.print inntable
  
  browser2.close