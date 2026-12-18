# talkflow

**¡Dictado gratuito y de código abierto que funciona directamente en tu Mac!**

Mantén presionada la tecla `fn`, habla y suéltala. Tus palabras se escribirán automáticamente en la aplicación que estés utilizando.

## Contenido

- Características
- Descarga
- Cómo funciona
- Primera configuración
- Privacidad
- Desinstalación
- Solución de problemas
- Contribuciones
- Licencia

## Características

- **Funciona en todas las aplicaciones.** El texto aparece en el campo que estés utilizando, ya sea un chat, correo electrónico, terminal o documento.
- **Privacidad desde el diseño.** El reconocimiento de voz se realiza mediante Whisper (`whisper.cpp`) directamente en tu procesador. Funciona incluso sin conexión Wi-Fi.
- **Gratis y sin necesidad de una cuenta.** No necesitas registrarte, pagar una suscripción ni tienes límites de palabras.
- **Texto limpio.** Se encarga automáticamente de la puntuación hablada, las listas y la eliminación de palabras de relleno.
- **Aprende tus palabras.** Recuerda los nombres y términos que corriges.
- **Tu propio atajo de teclado.** Utiliza `fn` de manera predeterminada o cualquier otra tecla o combinación que configures.
- **Pantalla de inicio.** Muestra las palabras dictadas, tu velocidad al hablar, tu racha diaria y el tiempo que has ahorrado escribiendo.
- **Notas de reuniones.** Desde la sección Notas de la aplicación, puedes grabar una llamada y obtener una transcripción directamente en tu Mac, diferenciando las voces de los participantes. También puedes generar un resumen, tareas pendientes y preguntas sobre la reunión.
- **Manos libres.** Presiona dos veces `fn` para continuar dictando sin mantener la tecla presionada. Vuelve a presionarla para terminar o pulsa `esc` para cancelar.
- **Desde la barra de menú.** Inicia dictados, toma notas de reuniones y abre tus notas recientes desde el icono de la barra de menú.
- **Barra de grabación.** Mientras se graba una reunión, aparece una pequeña barra en la parte inferior de la pantalla que muestra el tiempo, los niveles de audio de ambas voces y el botón para detener la grabación. Puedes moverla a cualquier lugar.
- **Conexiones opcionales, desactivadas hasta que las actives** (Configuración > Conexiones):
  - **Recordatorios de reuniones.** Un minuto antes de una reunión de tu calendario, talkflow te ofrece unirte a la llamada y tomar notas. También muestra tus próximos eventos en la pantalla de inicio. Lee los calendarios que ya están configurados en la aplicación Calendario de tu Mac (Google, iCloud y Exchange), por lo que no necesitas iniciar sesión en Google.
  - **Claude puede leer tus notas.** Un servidor MCP local (`talkflowd --mcp`) permite que Claude Code, Claude Desktop y otras aplicaciones MCP consulten, busquen y lean tus notas de reuniones. Es de solo lectura, no requiere una cuenta ni conexión a Internet.
  - **Sincronización cifrada.** Mantiene tus notas sincronizadas entre tus Mac mediante una carpeta que tú eliges, como una carpeta de iCloud Drive. Las notas se cifran en tu Mac con una clave que solamente tus Mac poseen. El audio nunca se sincroniza.
  - **Azure AI Foundry.** Permite utilizar un modelo de Claude u OpenAI implementado en tu propio recurso de Foundry, en lugar de una clave directa.
  - **OpenRouter.** Permite utilizar cualquier modelo disponible en OpenRouter con tu propia clave para las notas de reuniones.

## Descarga

| Plataforma | Descarga |
|---|---|
| macOS (Apple Silicon) | https://talkflow.live/download/mac-apple-silicon |
| macOS (Intel) | https://talkflow.live/download/mac-intel |

**Requisitos:** macOS 13 o posterior.

El modelo de reconocimiento de voz necesita aproximadamente 200 MB de espacio en disco, además de unos 574 MB para el modelo opcional de mayor precisión, que se descarga solamente si activas la opción «Accurate final pass» en Configuración.

Las notas de reuniones requieren macOS 14.2 o posterior. Pueden utilizar ese mismo modelo más grande y, para diferenciar las voces (solamente en Apple Silicon), unos 21 MB adicionales de modelos de reconocimiento de hablantes. Ambos se descargan únicamente cuando los solicitas.

### Compilar desde el código fuente

Necesitas las herramientas de Swift (`xcode-select --install`) y `cmake` para compilar el motor de reconocimiento de voz.

```bash
git clone https://github.com/saamirkhrl/talkflow.git
cd talkflow
./install.sh
```

## Cómo funciona

1. Mantén presionada la tecla `fn` y habla.
2. Suelta la tecla `fn`.
3. Tus palabras se escribirán una sola vez en el campo de texto seleccionado cuando sueltes la tecla.

Nada se escribe mientras estás hablando, por lo que no se elimina ni se vuelve a escribir nada. Esto es lo que hace que la experiencia sea fluida.

**Por ahora, solamente admite inglés.**

Para utilizar otro atajo, abre **Configuración > Atajo** y selecciona Right Option, Right Command, Control + Option o graba tu propia combinación.

## Primera configuración

El proceso de instalación te guiará paso a paso:

1. **Permisos:** Micrófono y Accesibilidad. El permiso de Accesibilidad también permite que talkflow detecte la tecla `fn`, por lo que no necesita solicitar el permiso de Supervisión de entrada (Input Monitoring) ni aparecerá en esa sección. Las notas de reuniones solicitan un permiso adicional, Grabación de audio del sistema, la primera vez que grabas una reunión.
2. **Motor de reconocimiento de voz:** descarga el modelo de inglés (aproximadamente 190 MB) e inicia el motor en segundo plano. El motor (`whisper-server` de whisper.cpp) viene incluido dentro de la aplicación en `talkflow.app/Contents/Helpers/whisper-server`, por lo que no necesitas instalar Homebrew.

### Actualización desde una instalación basada en Homebrew

Si una versión anterior de talkflow configuró el motor utilizando `whisper-cpp` de Homebrew, talkflow trasladará automáticamente su servicio en segundo plano al motor incluido en la aplicación la próxima vez que se inicie, conservando tu modelo y configuración.

`whisper-cpp` de Homebrew permanecerá instalado. Si ningún otro programa lo necesita, puedes eliminarlo con:

```bash
brew uninstall whisper-cpp
```

## Privacidad

- **El reconocimiento de voz permanece en tu computadora.** Whisper transcribe el audio localmente en tu Mac. El audio del dictado se mantiene en la memoria y nunca se guarda en el disco.
- **Notas de reuniones.** Cuando haces clic en **Iniciar grabación** en Notas, talkflow graba el micrófono y, por separado, el sonido que reproduce tu Mac mediante un proceso Core Audio (macOS 14.2 o posterior, con el permiso de Grabación de audio del sistema).

  Nunca utiliza la Grabación de pantalla ni se conecta a la aplicación de reuniones.

  La grabación se guarda temporalmente en el disco hasta que se generan las notas. La eliminación del eco, la diferenciación de voces y la transcripción con Whisper se realizan directamente en tu Mac. El audio se elimina tan pronto como se guarda la transcripción.

  El audio solamente se conserva si ocurre un error al generar las notas o eliminar la grabación. En ese caso, la nota lo indicará y ofrecerá la opción de eliminarla.

  Las notas no utilizan Internet, excepto para dos descargas que tú solicitas (un modelo de voz más grande, de aproximadamente 574 MB, y modelos de reconocimiento de hablantes, de aproximadamente 21 MB, desde Hugging Face) y la opción de utilizar una clave de API.

  Los registros guardan cantidades y duraciones, pero nunca el contenido de lo que se dijo.

  **Es tu responsabilidad informar a los demás participantes que están siendo grabados. Las leyes sobre grabaciones varían según el lugar.**
- **Claves opcionales en la nube.** En Configuración > Claves de API puedes agregar tu propia clave de OpenAI (transcripción) o Anthropic (puntuación). En ese caso, la información se envía al proveedor correspondiente y se cobra a tu cuenta. Esta función permanece desactivada a menos que agregues una clave.

  Sin Apple Intelligence, las correcciones mediante IA (desactivadas de manera predeterminada) también utilizan la clave de Anthropic cuando la puntuación de Claude está activada. Esto significa que el texto dictado se envía a Anthropic en una segunda solicitud con costo.

  Los resúmenes, las tareas pendientes y la función «Preguntar» de las notas de reuniones utilizan tu clave una vez que la guardas. talkflow te solicita autorización antes de la primera solicitud. El texto de la transcripción de una reunión (nunca el audio) se envía a Anthropic o a OpenAI si solamente tienes una clave de OpenAI, y el costo se factura a tu cuenta.
- **Conexiones opcionales.** Cada conexión permanece desactivada hasta que tú la actives y explica su funcionamiento antes de habilitarla.
  - *Recordatorios de reuniones:* macOS solicita acceso al calendario la primera vez que activas esta función. Los eventos se leen únicamente en tu Mac. Los títulos y enlaces se mantienen en la memoria y nunca se guardan en el disco ni se envían a ningún lugar.
  - *Servidor MCP:* funciona solamente cuando una aplicación MCP que hayas configurado lo inicia. Se comunica con esa aplicación mediante una conexión local, sin abrir un puerto de red, y funciona en modo de solo lectura. Mientras la opción esté desactivada, responde a todas las solicitudes con información vacía. Lo que la aplicación conectada haga con la información que lee depende de esa aplicación.
  - *Sincronización cifrada:* cifra cada nota mediante AES-GCM utilizando una clave de 256 bits almacenada junto a tus claves de API en `~/Library/Application Support/com.samir.talkflow/sync-key` (solamente tú puedes leerla). Después, guarda únicamente los archivos cifrados en la carpeta que hayas elegido.

    Los nombres de los archivos y carpetas utilizan hashes cifrados con clave, por lo que la carpeta no revela qué nota contiene cada archivo.

    La clave llega a otra Mac únicamente si tú mismo llevas el código de recuperación hasta ella. talkflow no tiene un servidor propio.
  - *Azure AI Foundry:* envía el mismo texto de transcripción que enviaría la opción de clave anterior, pero a tu propio recurso de Foundry. El costo se factura a tu cuenta de Azure.
  - *OpenRouter:* envía el mismo texto de transcripción a OpenRouter y posteriormente al modelo que hayas seleccionado, únicamente después de guardar una clave. El costo se factura a tu cuenta de OpenRouter. El audio nunca sale de tu Mac.
- **Comprobación de actualizaciones.** La aplicación consulta GitHub para buscar actualizaciones poco después de iniciarse (cuando tienes conexión a Internet), cada pocas horas mientras está funcionando y cuando abres la ventana de la aplicación.

  Solamente descarga el pequeño archivo de manifiesto de la versión disponible.

  Las actualizaciones se instalan únicamente cuando haces clic para autorizarlas y cuando la descarga coincide con la suma de verificación SHA-256 de la versión publicada.
- **Conteo de instalaciones.** La primera vez que se ejecuta una versión oficial mientras estás conectado a Internet, envía una solicitud vacía para contar las instalaciones.

  No envía ningún identificador ni información sobre ti, tu computadora o tu uso de la aplicación. Una vez que se realiza correctamente, nunca vuelve a enviarla.

  Las versiones compiladas desde el código fuente no envían nada.
- **Tus datos** se almacenan en una sola carpeta:

  `~/Library/Application Support/talkflow/`

  - `stats.json` contiene tus estadísticas.
  - `settings.json` contiene tu configuración y las palabras aprendidas.
  - Las notas de reuniones se encuentran en `notes/<id>/` e incluyen la transcripción, los detalles de la nota y cualquier resumen o pregunta.

  A excepción de las palabras aprendidas, estos son los únicos textos de lo que se ha dicho que talkflow conserva.
- **Información completa:** consulta la política de privacidad en https://talkflow.live/privacy.

## Desinstalación

En **Configuración** de talkflow, desplázate hasta **Desinstalar talkflow** y haz clic en **Desinstalar...**.

Esto elimina:

- La aplicación.
- El motor de reconocimiento de voz.
- El servicio del motor que funciona en segundo plano.
- Los modelos de reconocimiento de voz.
- Las claves de API guardadas.
- Los registros.
- Los archivos de caché.
- El elemento de inicio de sesión.
- Los permisos de la aplicación.

No afecta a Homebrew ni a ningún programa instalado mediante este sistema.

Tu carpeta de datos, incluidas las notas de reuniones, se conserva para que, si vuelves a instalar la aplicación, puedas continuar donde lo dejaste.

Para comenzar completamente desde cero, elimina:

`~/Library/Application Support/talkflow/`

## Solución de problemas

| Problema | Solución |
|---|---|
| Mantener presionada la tecla fn no hace nada. | Haz clic derecho en el icono de talkflow en la barra de menú y selecciona **Finish setup...**. Sigue las instrucciones. Si acabas de conceder el permiso de Accesibilidad, presiona **Restart talkflow**. |
| El selector de emojis o el dictado se abre al presionar fn. | Ve a Configuración del sistema > Teclado > «Press the globe key to» > **Do Nothing**. |
| Las palabras nunca aparecen. | Es posible que el motor de reconocimiento de voz no esté funcionando. `curl http://127.0.0.1:8178/` debería responder. Registro: `~/Library/Logs/TalkFlow/whisper-server.log`. Reinícialo con `launchctl kickstart -k gui/$(id -u)/com.samir.talkflow.whisperserver`. |
| La configuración indica que falta el motor de reconocimiento de voz. | La aplicación está dañada o incompleta. Descarga talkflow nuevamente y reemplaza la copia que tienes en Aplicaciones. |
| Un permiso está activado, pero sigue sin funcionar (especialmente después de una actualización). | macOS está conservando el permiso para la versión anterior de la aplicación. Haz clic derecho en el icono de talkflow en la barra de menú, selecciona **Finish setup...** y presiona **Reset and allow again**. También puedes eliminar talkflow de esa lista en Configuración del sistema usando **-**, volver a agregarlo con **+** y activar el permiso. |

¿Sigues teniendo problemas? Abre un reporte en https://github.com/saamirkhrl/talkflow/issues/new e incluye tu versión de macOS y los pasos que intentaste.

## Contribuciones

¡Se aceptan reportes de errores, ideas y solicitudes de cambios!

- **Errores e ideas:** Abre un reporte en https://github.com/saamirkhrl/talkflow/issues. Incluye la versión de tu sistema operativo y los pasos para reproducir el problema.
- **Solicitudes de cambios:** Procura que cada cambio se enfoque en una sola modificación y explica cómo lo probaste.
- **Documentación:** Se aceptan correcciones de errores tipográficos y aclaraciones en el archivo README o en la carpeta `docs/`.
- **Problemas de seguridad:** No publiques un reporte público. Consulta `SECURITY.md` para informar problemas de forma privada.

## Licencia

talkflow se distribuye bajo la Licencia MIT.

