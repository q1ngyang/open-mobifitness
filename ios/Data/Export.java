// Export the Android baseline with java -cp <core.jar>:<kotlin-stdlib.jar> ios/Data/Export.java.
import java.util.*;
import org.openmobifitness.core.*;
class Export {
 public static void main(String[] args) {
 var w=new ArrayList<Workout>();
 for(Machine m:List.of(Machine.ELLIPTICAL,Machine.BIKE,Machine.ROWER,Machine.TREADMILL)) w.addAll(BuiltinPrograms.INSTANCE.forMachine(m));
 System.out.print(Exchange.INSTANCE.workouts(w));
 }
}
