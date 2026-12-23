public class Probe {
    public static void main(String[] a) throws Exception {
        final int[] n = {0};
        Thread t = new Thread() { public void run() { n[0] = new java.util.ArrayList<String>(java.util.Arrays.asList("a", "b")).size(); } };
        t.start(); t.join();
        System.out.println(n[0] == 2 ? "clokeos-art-ok" : "falsch");
        Runtime.getRuntime().halt(0);
    }
}
