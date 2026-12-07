// TCP proxy that adds the distance to the production database (about 38 ms round trip).
const net = require("node:net");
const ONE_WAY = Number(process.env.DELAY_MS || 19);
net
  .createServer((client) => {
    const up = net.connect(5599, "127.0.0.1");
    const pipe = (from, to) => {
      from.on("data", (d) => setTimeout(() => to.writable && to.write(d), ONE_WAY));
      from.on("end", () => setTimeout(() => to.end(), ONE_WAY));
      from.on("error", () => to.destroy());
      from.setNoDelay(true);
    };
    pipe(client, up);
    pipe(up, client);
  })
  .listen(5600, "127.0.0.1");
