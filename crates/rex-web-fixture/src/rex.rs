#[rex::module(web = "WebFixturePlatform")]
pub trait WebFixture {
    fn add(&self, a: i32, b: i32) -> i32;
    fn echo(&self, text: &str) -> String;
    fn reversed(&self, data: &[u8]) -> Vec<u8>;
    fn maybe(&self, value: Option<i32>) -> Option<i32>;
    fn sorted(&self, values: &[i32]) -> Vec<i32>;
    fn flip(&self, value: bool) -> bool;
    #[rex(get)]
    fn label(&self) -> String;
}