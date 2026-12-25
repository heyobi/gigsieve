"""Writes store/listing.json and checks Apple's length limits. Run: python -X utf8 store/make-listing.py"""
import json, pathlib
L = {}
L['en-US'] = dict(
name='Gigsieve: Gig Offer Checker',
subtitle='Take or skip? Real $ per hour',
keywords='delivery,driver,courier,earnings,calculator,mileage,profit,shift,tips,block,prop 22,hourly,dasher'.replace(',dasher',',gas,pay'),
promo='Every offer answered before the timer runs out: TAKE, SKIP or CLOSE CALL, after gas and car costs. On your phone only. No account, no subscription.',
description='''A delivery offer gives you seconds. Gigsieve reads the card on your screen and tells you what it is really worth: TAKE, SKIP or CLOSE CALL, with the dollars per hour left after gas and wear.

HOW IT WORKS
Start watching, choose to share your screen in the iOS sheet, and go back to your delivery app. When an offer appears, the answer shows in the Dynamic Island and on the Lock Screen. Turn on the voice and you do not even have to look.

THE REAL NUMBER
• Counts your time, your miles, your car and your gas price
• Three simple goals: more orders, balanced, or top pay only
• An extra order is judged together with the one you already have
• On a list of delivery blocks, one mark for each block
• Your week, order by order, read from your own earnings page

WHERE YOU DRIVE
Works in all 50 states and Washington, D.C. It knows the Prop 22 guarantee and city wages in California, Seattle's minimum per order and New York City's hourly minimum. These are estimates, not legal or financial advice.

PRIVATE BY DESIGN
Everything is read and decided on your iPhone. Screen images are never saved or sent. No account, no ads, no tracking, and Gigsieve never asks for your driver login.

ADVICE ONLY
Gigsieve never taps, accepts or declines for you. You decide.

FREE
The answer to every offer, the voice, the marks on block lists and your week.

GIGSIEVE PRO: PAY ONCE, NO SUBSCRIPTION
• Store memory: which stores keep you waiting, from your own last orders
• What each shift really paid per hour, waiting included, and your best hours
• Extra orders side by side: the extra alone, your order, both together
• Answers that learn your real pace and what each hour usually brings you

GOOD TO KNOW
iOS asks what to share each time you start watching, and shows an indicator while it is on. Offer cards in English are supported. Delivery apps change their screens, so an offer can sometimes be missed or misread.

Gigsieve is independent. It is not affiliated with or endorsed by any delivery company.''')
L['es-MX'] = dict(
name='Gigsieve: Ofertas de Reparto',
subtitle='¿Aceptar o no? $ real por hora',
keywords='repartidor,entregas,ganancias,calculadora,millas,propinas,turno,gasolina,bloque,conductor,pedido',
promo='Respuesta a cada oferta antes de que se acabe el tiempo, con gasolina y desgaste incluidos. Todo en tu teléfono. Sin cuenta y sin suscripción.',
description='''Una oferta de reparto te da unos segundos. Gigsieve lee la tarjeta en tu pantalla y te dice cuánto vale de verdad: TAKE (tómala), SKIP (déjala) o CLOSE CALL (casi igual), con los dólares por hora que quedan después de gasolina y desgaste.

CÓMO FUNCIONA
Empieza a observar, elige compartir tu pantalla en la ventana de iOS y vuelve a tu app de reparto. Cuando llega una oferta, la respuesta aparece en la Dynamic Island y en la pantalla bloqueada. Con la voz activada, también en español, ni siquiera tienes que mirar.

EL NÚMERO REAL
• Cuenta tu tiempo, tus millas, tu auto y el precio de tu gasolina
• Tres metas sencillas: más pedidos, equilibrado o solo la mejor paga
• Un pedido extra se evalúa junto con el que ya llevas
• En una lista de bloques, una marca para cada bloque
• Tu semana, pedido por pedido, leída de tu propia página de ganancias

DÓNDE MANEJAS
Funciona en los 50 estados de EE. UU. y en Washington, D. C. Conoce la garantía Prop 22 y los salarios por ciudad de California, el mínimo por pedido de Seattle y el mínimo por hora de la ciudad de Nueva York. Son estimaciones, no asesoría legal ni financiera.

PRIVADO
Todo se lee y se decide en tu iPhone. Las imágenes de la pantalla nunca se guardan ni se envían. Sin cuenta, sin anuncios, sin rastreo, y Gigsieve nunca pide tu acceso de repartidor.

SOLO CONSEJO
Gigsieve nunca toca, acepta ni rechaza por ti. Tú decides.

GRATIS
La respuesta a cada oferta, la voz, las marcas en listas de bloques y tu semana.

GIGSIEVE PRO: UN SOLO PAGO, SIN SUSCRIPCIÓN
• Memoria de tiendas: cuáles te hacen esperar, según tus últimos pedidos
• Cuánto pagó de verdad cada turno por hora, con la espera incluida, y tus mejores horas
• Pedidos extra lado a lado: el extra solo, tu pedido y los dos juntos
• Respuestas que aprenden tu ritmo real y lo que suele darte cada hora

BUENO SABER
La app está en inglés. iOS pregunta qué compartir cada vez que empiezas y muestra un indicador mientras está activo. Lee tarjetas de ofertas en inglés. Las apps de reparto cambian sus pantallas, así que alguna oferta puede perderse o leerse mal.

Gigsieve es independiente. No está afiliada a ninguna empresa de reparto ni cuenta con su respaldo.''')
LIMIT = dict(name=30, subtitle=30, keywords=100, promo=170, description=4000)
for loc, t in L.items():
    for k, n in LIMIT.items():
        assert len(t[k]) <= n, (loc, k, len(t[k]))
        print(loc, k, len(t[k]), '/', n)
IAP = {'en-US': dict(name='Gigsieve Pro', description='Store memory, shift results, best hours. Once.'),
       'es-MX': dict(name='Gigsieve Pro', description='Tiendas, turnos y mejores horas. Un solo pago.')}
for t in IAP.values(): assert len(t['name']) <= 30 and len(t['description']) <= 55, len(t['description'])
pathlib.Path(__file__).with_name('listing.json').write_text(json.dumps(dict(texts=L, iap=IAP), ensure_ascii=False, indent=1), encoding='utf-8')
