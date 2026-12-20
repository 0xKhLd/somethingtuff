# somethingtuff

a fivem script where you spin a pistol on your finger, throw it at someone and catch it when it comes back.

![preview](media/tuff.gif)

- custom animation
- works on players and npcs
- you can walk and run while doing it
- no damage, the target only flinches

## installation

put `somethingtuff` in your resources folder and add this to your `server.cfg`:

```
ensure somethingtuff
```

needs onesync. no framework required, works with ox_inventory.

## usage

| | |
|---|---|
| `/tuff` | start or stop |
| `E` | spin and throw at whoever you look at |
| `Backspace` | stop |

the command, keys and models are in `config.lua`.
