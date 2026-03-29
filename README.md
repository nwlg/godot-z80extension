# Z80Node Plugin for Godot 4.2+

Este es un plugin GDExtension para Godot que expone un emulador de CPU Z80 completo y preciso a nivel de ciclos (basado en `floooh/chips`) a GDScript a través de la clase `Z80Node` (que hereda de `Node`).

## Añadir a la Escena

1. Copia la carpeta o compila el plugin en tu proyecto de Godot.
2. Abre tu escena principal, haz clic en "Añadir Nuevo Nodo" y busca **Z80Node**.

---

## API Expuesta a GDScript

### 1. Memoria y Carga de ROM
El nodo aloja internamente un arreglo contiguo de 64 KB de RAM (direcciones `0x0000` a `0xFFFF`).

* `load_binary(data: PackedByteArray, base_addr: int)`: Copia de forma rápida el contenido del array en la memoria interna a partir de la dirección dada. Ideal para cargar una ROM.
* `get_memory() -> PackedByteArray`: Retorna una copia exacta de los 64 KB completos de memoria actual.
* `set_memory(data: PackedByteArray)`: Sobrescribe la memoria al completo. El `data` suministrado debe tener 64 KB.
* `mem_read(addr: int) -> int`: Lee un único byte devolviendo su valor entero (`0-255`).
* `mem_write(addr: int, val: int)`: Escribe un byte en la dirección proporcionada.

### 2. Ejecución y Control (CPU Cycle Engine)
La ejecución del emulador se basa en "Ciclos T" (T-states). En lugar de ejecutarse infinitamente, tú controlas cuántos ciclos avanza la CPU (habitualmente en el bucle `_process`).

* `execute_cycles(n: int) -> int`: Avisa al motor que avance un número "n" de ciclos. Puede devolver ciclos sobrantes dado que el Z80 no corta una instrucción a la mitad.
* `reset()`: Gatilla un reset de hardware simulado de la CPU. (Limpia registros vitales pero no borra la memoria).

### 3. Interrupciones por Hardware
El procesador posee sus típicos pines NMI e INT listos para ser estimulados externamente.

* `trigger_int(bus_data: int)`: Envía una señal de interrupción al procesador. Adicionalmente inyecta un byte de datos dentro del bus de datos en el ciclo de ACK. Míralo como una inyección de vector. (Para el VBLANK en las MSX, normalmente se escribe: `0xFF`).
* `trigger_nmi()`: Causa una interrupción de hardware NO enmascarable.

### 4. Puertos I/O
El Z80 original se comunicaba por puertos de periféricos usando `IN A,(n)` y `OUT (n),A`. En vez de que tengas que capturar ciclos individualmente GDScript usa 256 "puertos" bufferizados estáticos internos en el nodo.

* `set_port_in(port: int, value: int)`: Cuando el Z80 ejecute un `IN A,(n)`, leerá de forma automática lo que fijaste aquí.
* `get_port_out(port: int) -> int`: Aquí puedes leer el último valor que el Z80 intentó exportar vía `OUT (n),A` a un puerto específico. 

### 5. Depuración y Verificación de Estado (Registers)
* `set_pc(addr: int)`: Salta forzosamente la ejecución. Establece el Contador de Programa (PC) a la dirección provista. (Muy usado después de inicializar la placa para lanzar el juego).
* `get_registers() -> Dictionary`: Retorna un diccionario con el valor actual individual de los pines y registros internos de la CPU.

---

## Ejemplo Básico de Uso (GDScript MSX1)

```gdscript
extends Node

@onready var z80 = $Z80Node

func _ready():
    # Simulando el Carga de un Cartucho MSX
    # (El header MSX "AB" está en la pos 0x4000)
    var f = FileAccess.open("res://juego.rom", FileAccess.READ)
    var rom_data = f.get_buffer(f.get_length())
    
    # 1. Cargamos el juego en la RAM a partir de 0x4000
    z80.load_binary(rom_data, 0x4000)
    
    # 2. Inicializamos el contador al comienzo del Header del ROM
    z80.set_pc(0x4000)

func _process(delta):
    # Reloj MSX NTSC oscila ~3.579545 MHz
    # Dividido en 60 fotogramas da ~59659 Ciclos-T por "delta / frame" 
    var extra = z80.execute_cycles(59659)
    
    # Cada que finalice nuestro fotograma en pantalla, avisamos 
    # simulando un Vertical Blank Interrupt (VBI) colocando el bus abierto.
    z80.trigger_int(0xFF)
```
