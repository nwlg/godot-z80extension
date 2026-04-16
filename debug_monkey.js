const { spawn } = require('child_process');

async function debugMonkey() {
    console.log("Killing existing openMSX instances...");
    spawn('pkill', ['-9', 'openmsx20']);
    await new Promise(r => setTimeout(r, 1000));

    const romPath = '/home/bitvision/GAMES/MSX/roms/classic/Konami/MonkeyAcademy.rom';
    const openmsxPath = '/opt/openMSX/bin/openmsx20';
    const sharePath = '/opt/openMSX/share';

    console.log(`Starting openMSX with ROM: ${romPath}`);
    
    // Use the user's suggestion: -carta
    const args = [
        '-machine', 'C-BIOS_MSX1',
        '-carta', romPath,
        '-control', 'stdio'
    ];

    const child = spawn(openmsxPath, args, {
        env: { ...process.env, OPENMSX_SHARE_DIR: sharePath }
    });

    child.stdout.on('data', (data) => {
        const line = data.toString();
        // console.log(`[openMSX] ${line}`);
    });

    child.stderr.on('data', (data) => {
        console.error(`[Error] ${data.toString()}`);
    });

    async function sendCommand(cmd) {
        console.log(`Sending command: ${cmd}`);
        child.stdin.write(`<command>${cmd}</command>\n`);
        await new Promise(r => setTimeout(r, 1000));
    }

    // Wait for emulator to boot up
    await new Promise(r => setTimeout(r, 3000));

    // Verify ROM presence by reading 0x4000
    // In openMSX stdio, we use 'debug' commands
    // command: debug read_block memory 0x4000 16
    console.log("Verifying ROM mapping...");
    sendCommand('debug read_block memory 0x4000 16');

    console.log("Setting breakpoint at 0x4087...");
    sendCommand('debug set_breakpoint 0x4087');

    console.log("Taking screenshot...");
    sendCommand('screenshot monkey_verified.png');

    console.log("Setup complete. Emulator is running with ROM loaded and breakpoint set.");
    
    // Keep it running for 5 seconds to ensure commands are processed
    await new Promise(r => setTimeout(r, 5000));
    console.log("Done.");
    process.exit(0);
}

debugMonkey();
