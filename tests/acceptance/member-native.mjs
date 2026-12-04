import {pathToFileURL} from "node:url";

const {chromium} = await import(pathToFileURL(process.env.HANMOTO_PLAYWRIGHT_MODULE).href);
const viewerCheck = process.argv[2] === "--viewer";
const browser = await chromium.launch(viewerCheck ? {
  args: ["--host-resolver-rules=MAP *.test 127.0.0.1", "--no-proxy-server"],
} : {});
try {
  const page = await browser.newPage({ignoreHTTPSErrors: true});
  if (viewerCheck) {
    await page.goto(process.argv[3]);
    await page.getByRole("button", {name: "Reader", exact: true}).click();
    const entry = page.frameLocator("iframe").getByText("First member revision", {exact: true});
    await entry.waitFor();
    await entry.evaluate(async element => {
      if (document.readyState !== "complete") {
        await new Promise(resolve => window.addEventListener("load", resolve, {once: true}));
      }
      if (getComputedStyle(element).color !== "rgb(8, 60, 120)") throw new Error("The linked stylesheet did not render.");
    });
  } else {
    await page.goto(process.argv[2]);
    await page.getByRole("button", {name: process.env.HANMOTO_FIXTURE_PERSON, exact: true}).click();
    await page.getByText("Sign-in response received.", {exact: false}).waitFor();
  }
} finally {
  await browser.close();
}
