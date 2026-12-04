import {pathToFileURL} from "node:url";

const {chromium} = await import(pathToFileURL(process.env.HANMOTO_PLAYWRIGHT_MODULE).href);
const browser = await chromium.launch();
try {
  const page = await browser.newPage({ignoreHTTPSErrors: true});
  await page.goto(process.argv[2]);
  await page.getByRole("button", {name: process.env.HANMOTO_FIXTURE_PERSON, exact: true}).click();
  await page.getByText("Sign-in response received.", {exact: false}).waitFor();
} finally {
  await browser.close();
}
