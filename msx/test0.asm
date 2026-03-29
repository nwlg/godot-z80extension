	output test.bin
	org  8000h          ; Dirección de carga
Inicio:
    ld   a, (9000h)     ; Lee primer byte en A
    ld   b, a           ; Guarda el primer valor en B
    ld   a, (9001h)     ; Lee segundo byte en A
    add  a, b           ; Suma A = A + B  (resultado en A)
    ld   (9002h), a     ; Guarda el resultado en 0x9002
    jr	$

    end
